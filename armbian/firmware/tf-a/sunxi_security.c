/*
 * Copyright (c) 2017-2020, Arm Limited and Contributors. All rights reserved.
 *
 * SPDX-License-Identifier: BSD-3-Clause
 */

#include <arch_helpers.h>
#include <common/debug.h>
#include <lib/mmio.h>

#include <sunxi_ccu.h>
#include <sunxi_mmap.h>
#include <sunxi_private.h>
#include <sunxi_spc.h>

#define DMA_SEC_REG		0x20

/*
 * A64 DMA bus gate: CCU + 0x60, bit 6 (same bit index as RST_BUS_DMA
 * in AHB1_RST_REG0). While this gate is closed, the DMA register block
 * does not respond to writes: they are silently dropped and reads return
 * the reset value. U-Boot's SPL leaves the gate closed, so the write to
 * DMA_SEC below used to be lost, leaving DMA_SEC at 0 and making every
 * descriptor fetch fail with -EIO in Linux.
 *
 * Open the gate, settle it, then program DMA_SEC.
 */
#define DMA_BUS_GATE_REG	(SUNXI_CCU_BASE + 0x60)
#define DMA_BUS_GATE_BIT	BIT(6)

/*
 * Setup the peripherals to be accessible by non-secure world.
 * This will not work for the Secure Peripherals Controller (SPC) unless
 * a fuse it burnt (seems to be an erratum), but we do it nevertheless,
 * to allow booting on boards using secure boot.
 */
void sunxi_security_setup(void)
{
	int i;
	uint32_t gate, dma_sec;

	INFO("Configuring SPC Controller\n");
	/* SPC setup: set all devices to non-secure */
	for (i = 0; i < SUNXI_SPC_NUM_PORTS; i++)
		mmio_write_32(SUNXI_SPC_DECPORT_SET_REG(i), 0xffffffff);

	/* set MBUS clocks, bus clocks (AXI/AHB/APB) and PLLs to non-secure */
	mmio_write_32(SUNXI_CCU_SEC_SWITCH_REG, 0x7);

	/* Set R_PRCM bus clocks to non-secure */
	mmio_write_32(SUNXI_R_PRCM_SEC_SWITCH_REG, 0x1);

	/*
	 * Open the DMA bus gate first: without it the write below never
	 * reaches the DMA register block.
	 */
	gate = mmio_read_32(DMA_BUS_GATE_REG);
	mmio_write_32(DMA_BUS_GATE_REG, gate | DMA_BUS_GATE_BIT);
	dsb();
	gate = mmio_read_32(DMA_BUS_GATE_REG);

	/* Set all DMA channels to non-secure (0xff, as the vendor ATF does) */
	mmio_write_32(SUNXI_DMA_BASE + DMA_SEC_REG, 0xff);
	dsb();

	dma_sec = mmio_read_32(SUNXI_DMA_BASE + DMA_SEC_REG);

	INFO("BL31: DMA gate 0x%08x, DMA_SEC readback 0x%08x\n", gate, dma_sec);
}
