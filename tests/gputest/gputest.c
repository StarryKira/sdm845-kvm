/* Headless GPU smoke test: EGL surfaceless + GLES2, render to FBO, verify pixels. */
#define EGL_EGLEXT_PROTOTYPES
#include <EGL/egl.h>
#include <EGL/eglext.h>
#include <GLES2/gl2.h>
#include <stdio.h>
#include <stdlib.h>
#include <time.h>

#define W 1024
#define H 1024
static const char *vs = "attribute vec2 p; void main(){gl_Position=vec4(p,0.,1.);}";
/* per-pixel loop so the GPU does real ALU work; result is deterministic */
static const char *fs = "precision highp float; uniform float k;"
	"void main(){ float a=0.; for(int i=0;i<256;i++){ a=fract(a*1.0001+k); }"
	" gl_FragColor=vec4(0.25,0.5,0.75,1.0)+vec4(a*1e-6); }";

static GLuint sh(GLenum t, const char *src)
{
	GLuint s = glCreateShader(t); GLint ok;
	glShaderSource(s, 1, &src, NULL); glCompileShader(s);
	glGetShaderiv(s, GL_COMPILE_STATUS, &ok);
	if (!ok) { char l[512]; glGetShaderInfoLog(s, 512, NULL, l); fprintf(stderr, "shader: %s\n", l); exit(1); }
	return s;
}

int main(void)
{
	EGLDisplay d = eglGetPlatformDisplay(EGL_PLATFORM_SURFACELESS_MESA, EGL_DEFAULT_DISPLAY, NULL);
	if (!eglInitialize(d, NULL, NULL)) { puts("eglInitialize failed"); return 1; }
	eglBindAPI(EGL_OPENGL_ES_API);
	EGLint ca[] = { EGL_CONTEXT_CLIENT_VERSION, 2, EGL_NONE };
	EGLContext c = eglCreateContext(d, EGL_NO_CONFIG_KHR, EGL_NO_CONTEXT, ca);
	if (!c || !eglMakeCurrent(d, EGL_NO_SURFACE, EGL_NO_SURFACE, c)) { puts("context failed"); return 1; }
	printf("GL_RENDERER: %s\n", glGetString(GL_RENDERER));

	GLuint tex, fbo;
	glGenTextures(1, &tex); glBindTexture(GL_TEXTURE_2D, tex);
	glTexImage2D(GL_TEXTURE_2D, 0, GL_RGBA, W, H, 0, GL_RGBA, GL_UNSIGNED_BYTE, NULL);
	glGenFramebuffers(1, &fbo); glBindFramebuffer(GL_FRAMEBUFFER, fbo);
	glFramebufferTexture2D(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, tex, 0);
	if (glCheckFramebufferStatus(GL_FRAMEBUFFER) != GL_FRAMEBUFFER_COMPLETE) { puts("fbo incomplete"); return 1; }

	GLuint p = glCreateProgram();
	glAttachShader(p, sh(GL_VERTEX_SHADER, vs)); glAttachShader(p, sh(GL_FRAGMENT_SHADER, fs));
	glBindAttribLocation(p, 0, "p"); glLinkProgram(p); glUseProgram(p);
	static const float q[] = { -1, -1, 1, -1, -1, 1, 1, 1 };
	glVertexAttribPointer(0, 2, GL_FLOAT, GL_FALSE, 0, q); glEnableVertexAttribArray(0);
	glViewport(0, 0, W, H);

	struct timespec t0, t1; int frames = 2000;
	clock_gettime(CLOCK_MONOTONIC, &t0);
	for (int i = 0; i < frames; i++) {
		glUniform1f(glGetUniformLocation(p, "k"), i * 0.001f);
		glDrawArrays(GL_TRIANGLE_STRIP, 0, 4);
		if (i % 10 == 9) glFlush();
	}
	glFinish();
	clock_gettime(CLOCK_MONOTONIC, &t1);
	double s = (t1.tv_sec - t0.tv_sec) + (t1.tv_nsec - t0.tv_nsec) / 1e9;

	static unsigned char px[W * H * 4];
	glReadPixels(0, 0, W, H, GL_RGBA, GL_UNSIGNED_BYTE, px);
	long bad = 0;
	for (long i = 0; i < W * H; i++)
		if (abs(px[i*4] - 64) > 1 || abs(px[i*4+1] - 128) > 1 || abs(px[i*4+2] - 191) > 1 || px[i*4+3] != 255) bad++;
	printf("pixel[0]=%d,%d,%d,%d  bad=%ld/%d  GL error=0x%x\n", px[0], px[1], px[2], px[3], bad, W * H, glGetError());
	printf("%d frames %dx%d x256-iter shader in %.3f s = %.1f fps, %.2f Gpix-iter/s\n",
	       frames, W, H, s, frames / s, frames * (double)W * H * 256 / s / 1e9);
	return bad != 0;
}
