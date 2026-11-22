hypstub845.elf: hypstub845.S hypstub845.ld
	gcc -nostdlib -static -Wl,-T,hypstub845.ld -Wl,--build-id=none -Wl,-z,max-page-size=4096 -o $@ hypstub845.S

clean:
	rm -f *.elf *.mbn
