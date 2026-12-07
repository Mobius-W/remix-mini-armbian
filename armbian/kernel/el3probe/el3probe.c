/*
 * EL3 probe for the Remix Mini (A64/H64).
 *
 * PSCI_VERSION (0x84000000):
 *   0x2 ................ U-Boot's own ARMv8 PSCI, TF-A not running
 *   0x10000/0x10001 .... real TF-A
 *
 * SiP register access:
 *   0xC000FF05/06 ....... vendor FIDs, OEN = 0 -> handled by arm_arch_svc,
 *                        always SMC_UNK in mainline TF-A
 *   0xC200FF05/06 ....... same service moved to OEN = 2 (SiP), routes to our
 *                        handler in sunxi_sip_svc.c
 *
 * Module parameters:
 *   dowrite=1  write "val" (default 0xff) to DMA_SEC through EL3, then read back
 */
#include <linux/module.h>
#include <linux/kernel.h>
#include <linux/moduleparam.h>
#include <linux/arm-smccc.h>

#define PSCI_VERSION		0x84000000UL
#define SIP_READ_VENDOR		0xC000FF05UL
#define SIP_WRITE_VENDOR	0xC000FF06UL
#define SIP_READ_SIP		0xC200FF05UL
#define SIP_WRITE_SIP		0xC200FF06UL

#define DMA_SEC			0x01c02020UL
#define CCU_GATE0		0x01c20060UL	/* not whitelisted, for deny test */

static int dowrite;
static int val = 0xff;
module_param(dowrite, int, 0644);
module_param(val, int, 0644);

static void call(const char *tag, unsigned long fid, unsigned long a1,
		 unsigned long a2)
{
	struct arm_smccc_res res;

	memset(&res, 0, sizeof(res));
	arm_smccc_smc(fid, a1, a2, 0, 0, 0, 0, 0, &res);
	pr_info("el3probe: %-26s fid=0x%08lx a1=0x%08lx a2=0x%08lx -> x0=0x%08lx x1=0x%08lx\n",
		tag, fid, a1, a2, (unsigned long)res.a0, (unsigned long)res.a1);
}

static int __init el3probe_init(void)
{
	pr_info("el3probe: ================= PSCI identity =================\n");
	call("PSCI_VERSION", PSCI_VERSION, 0, 0);

	pr_info("el3probe: ============ vendor FIDs (OEN 0) ==============\n");
	call("vendor READ 0xC000FF05", SIP_READ_VENDOR, DMA_SEC, 0);

	pr_info("el3probe: ============ SiP FIDs (OEN 2) =================\n");
	call("sip READ DMA_SEC", SIP_READ_SIP, DMA_SEC, 0);
	call("sip READ CCU_GATE0(deny)", SIP_READ_SIP, CCU_GATE0, 0);
	call("sip bogus FID", 0xC200FF01UL, 0, 0);

	if (dowrite) {
		pr_info("el3probe: ============ writing DMA_SEC = 0x%x ==========\n", val);
		call("sip WRITE DMA_SEC", SIP_WRITE_SIP, DMA_SEC, (unsigned long)val);
		call("sip READ  back", SIP_READ_SIP, DMA_SEC, 0);
	}

	pr_info("el3probe: x0==0xffffffffffffffff => service absent (SMC_UNK)\n");
	return 0;
}

static void __exit el3probe_exit(void) { }

module_init(el3probe_init);
module_exit(el3probe_exit);
MODULE_LICENSE("GPL");
MODULE_DESCRIPTION("EL3 / SiP probe for Remix Mini");
