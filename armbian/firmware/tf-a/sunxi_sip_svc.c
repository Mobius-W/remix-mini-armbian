/*
 * Allwinner SiP runtime service for the Remix Mini (A64/H64).
 *
 * Implements the vendor EL3 service pair used by Allwinner BSP kernels:
 *   0xC000FF05  read  secure register  (x1 = address)
 *   0xC000FF06  write secure register  (x1 = address, x2 = value)
 *
 * The handler is deliberately whitelisted to the DMA secure attribute
 * register only, so it cannot become an arbitrary EL3 read/write primitive.
 *
 * SPDX-License-Identifier: BSD-3-Clause
 */

#include <common/debug.h>
#include <common/runtime_svc.h>
#include <lib/mmio.h>
#include <smccc_helpers.h>

#include <sunxi_mmap.h>

/*
 * Function IDs.
 *
 * The vendor monitor uses 0xC000FF05/0xC000FF06, but 0xC000FF0x has
 * OEN = bits[29:24] = 0, i.e. the ARM Architecture Service range, which is
 * already claimed by arm_arch_svc. TF-A dispatches runtime services on the
 * (OEN, call type) pair, so a descriptor registered for OEN_SIP (2) would
 * never see those calls and would always answer SMC_UNK.
 *
 * Use OEN = 0x02 (SiP) instead: the FID becomes 0xC200FF05/0xC200FF06 and it
 * routes to this handler. Only the FID changes; semantics are identical.
 */
#define SUNXI_SIP_READ_SEC_REG		0xC200FF05U
#define SUNXI_SIP_WRITE_SEC_REG		0xC200FF06U

/* Only this register may be touched through the service. */
#define SUNXI_SIP_ALLOWED_REG		(SUNXI_DMA_BASE + 0x20U)	/* DMA_SEC */

static bool sunxi_sip_reg_allowed(u_register_t addr)
{
	return (uint32_t)addr == (uint32_t)SUNXI_SIP_ALLOWED_REG;
}

static uintptr_t sunxi_sip_handler(uint32_t smc_fid,
				   u_register_t x1, u_register_t x2,
				   u_register_t x3, u_register_t x4,
				   void *cookie, void *handle,
				   u_register_t flags)
{
	switch (smc_fid) {
	case SUNXI_SIP_READ_SEC_REG:
		if (!sunxi_sip_reg_allowed(x1)) {
			WARN("SiP: read of non-whitelisted reg 0x%lx denied\n",
			     (unsigned long)x1);
			SMC_RET1(handle, (u_register_t)SMC_UNK);
		}
		SMC_RET1(handle, (u_register_t)mmio_read_32((uintptr_t)x1));

	case SUNXI_SIP_WRITE_SEC_REG:
		if (!sunxi_sip_reg_allowed(x1)) {
			WARN("SiP: write to non-whitelisted reg 0x%lx denied\n",
			     (unsigned long)x1);
			SMC_RET1(handle, (u_register_t)SMC_UNK);
		}
		mmio_write_32((uintptr_t)x1, (uint32_t)x2);
		SMC_RET1(handle, 0U);

	default:
		SMC_RET1(handle, (u_register_t)SMC_UNK);
	}
}

/* SiP service: fast calls, OEM range 0xC0000000..0xC000FFFF */
DECLARE_RT_SVC(
	sunxi_sip_svc,
	OEN_SIP_START,
	OEN_SIP_END,
	SMC_TYPE_FAST,
	NULL,
	sunxi_sip_handler
);
