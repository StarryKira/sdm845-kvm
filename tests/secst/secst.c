// SPDX-License-Identifier: GPL-2.0
/* Read-only query: TZ_INFO_GET_SECURE_STATE (SCM svc 0x06 cmd 0x04) */
#include <linux/module.h>
#include <linux/arm-smccc.h>

#define SIP_ID(svc, cmd) ARM_SMCCC_CALL_VAL(ARM_SMCCC_STD_CALL, ARM_SMCCC_SMC_64, \
		ARM_SMCCC_OWNER_SIP, ((svc) << 8) | (cmd))

static int __init secst_init(void)
{
	struct arm_smccc_res r;
	u32 query = ((0x06 << 8) | 0x04) | (ARM_SMCCC_OWNER_SIP << ARM_SMCCC_OWNER_SHIFT);
	int i;

	for (i = 0; i < 10; i++) {
		arm_smccc_smc(SIP_ID(0x06, 0x01), 1 /* 1 val arg */, query, 0, 0, 0, 0, 0, &r);
		if (r.a0 != 1) break;
	}
	pr_info("secst: is_call_avail(GET_SECURE_STATE): a0=%ld a1=%#lx\n", r.a0, r.a1);

	for (i = 0; i < 10; i++) {
		arm_smccc_smc(SIP_ID(0x06, 0x04), 0, 0, 0, 0, 0, 0, 0, &r);
		if (r.a0 != 1) break;
	}
	pr_info("secst: get_secure_state: a0=%ld a1=%#lx a2=%#lx a3=%#lx\n", r.a0, r.a1, r.a2, r.a3);
	return -EAGAIN; /* never stay loaded */
}
module_init(secst_init);
MODULE_LICENSE("GPL");
