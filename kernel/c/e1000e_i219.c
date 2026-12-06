/* SPDX-License-Identifier: GPL-2.0-only */
/* Copyright(c) 1999 - 2018 Intel Corporation. */
/* Copyright (c) 2026 Alexander Medvednikov */
/* Tiger Lake PCH sequences adapted from Linux 6.6.157 e1000e's ich8lan.c,
 * mac.c, phy.c and netdev.c. Vinix owns the rings and the network stack. */
#include <stdint.h>
#include <stdbool.h>

extern uint32_t vinix_e1000e_read_reg(uint32_t reg);
extern void vinix_e1000e_write_reg(uint32_t reg, uint32_t value);
extern void vinix_e1000e_delay_us(uint32_t us);
extern void kprintf(const char *format, ...);

#define BIT(n) (UINT32_C(1) << (n))
#define er32 vinix_e1000e_read_reg
#define ew32 vinix_e1000e_write_reg
#define delay_us vinix_e1000e_delay_us

enum {
    CTRL = 0x0000, STATUS = 0x0008, CTRL_EXT = 0x0018, MDIC = 0x0020,
    FEXTNVM3 = 0x003c, ICR = 0x00c0, IMC = 0x00d8, FEXTNVM7 = 0x00e4,
    RCTL = 0x0100, TCTL = 0x0400, PBA = 0x1000, EXTCNF_CTRL = 0x0f00,
    PBECCSTS = 0x100c, KABGTXD = 0x3004, TXDCTL0 = 0x3828, TXDCTL1 = 0x3928,
    TARC0 = 0x3840, TARC1 = 0x3940, RFCTL = 0x5008, WUC = 0x5800,
    GCR = 0x5b00, H2ME = 0x5b50, FWSM = 0x5b54, FFLT_DBG = 0x5f04,
};

static void change_reg(uint32_t reg, uint32_t clear, uint32_t set)
{
    ew32(reg, (er32(reg) & ~clear) | set);
}

static bool wait_reg(uint32_t reg, uint32_t mask, uint32_t value,
                     uint32_t interval_us, unsigned attempts)
{
    for (unsigned i = 0; i < attempts; ++i) {
        uint32_t current = er32(reg);
        if (current != UINT32_MAX && (current & mask) == value)
            return true;
        delay_us(interval_us);
    }
    return false;
}

/* e1000_acquire_swflag_ich8lan: serialize with the management engine. The
 * Vinix device lifecycle serializes the software side of PHY access. */
static bool acquire_swflag(void)
{
    if (!wait_reg(EXTCNF_CTRL, BIT(5), 0, 1000, 100))
        return false;
    change_reg(EXTCNF_CTRL, 0, BIT(5));
    if (wait_reg(EXTCNF_CTRL, BIT(5), BIT(5), 1000, 1000))
        return true;
    change_reg(EXTCNF_CTRL, BIT(5), 0);
    return false;
}

/* e1000e_{read,write}_phy_reg_mdic, with the HV page selection. Page zero
 * uses PHY address 2, and the internal control pages use PHY address 1. */
static bool mdic(unsigned address, unsigned reg, uint16_t *data, bool write)
{
    uint32_t command = (address << 21) | (reg << 16);
    command |= write ? BIT(26) | *data : BIT(27);
    ew32(MDIC, command);
    for (unsigned i = 0; i < 192; ++i) {
        delay_us(50);
        uint32_t value = er32(MDIC);
        if (!(value & BIT(28)))
            continue;
        if ((value & BIT(30)) || ((value >> 16) & 31) != reg)
            return false;
        if (!write)
            *data = (uint16_t)value;
        return true;
    }
    return false;
}

static bool phy_update(unsigned page, unsigned reg, uint16_t clear, uint16_t set)
{
    unsigned address = page >= 768 ? 1 : 2;
    uint16_t data = (uint16_t)(page << 5);
    if (reg > 15 && !mdic(1, 31, &data, true))
        return false;
    if (!mdic(address, reg, &data, false))
        return false;
    data = (data & ~clear) | set;
    return mdic(address, reg, &data, true);
}

/* e1000_disable_ulp_lpt_lp's firmware handshake, or its PHY register
 * sequence on machines without a valid management firmware. */
static bool wake_phy(void)
{
    if (er32(FWSM) & BIT(15)) {
        change_reg(H2ME, BIT(11), BIT(12));
        bool ready = wait_reg(FWSM, BIT(10), 0, 10000, 250);
        change_reg(H2ME, BIT(12), 0);
        return ready;
    }
    if (!acquire_swflag())
        return false;
    bool ready = phy_update(769, 23, BIT(0), 0);
    if (!ready) {
        /* Toggle LANPHYPC as in e1000_toggle_lanphypc_pch_lpt. */
        change_reg(FEXTNVM3, 0x0c000000, 0x08000000);
        change_reg(CTRL, BIT(17), BIT(16));
        (void)er32(STATUS);
        delay_us(20);
        change_reg(CTRL, BIT(16), 0);
        (void)wait_reg(CTRL_EXT, BIT(2), BIT(2), 5000, 20);
        delay_us(30000);
        change_reg(CTRL_EXT, 0, BIT(11));
        delay_us(50000);
        ready = phy_update(769, 23, BIT(0), 0);
    }
    change_reg(CTRL_EXT, BIT(11), 0);
    if (ready) {
        ready = phy_update(770, 17, 0, BIT(14)) &&
                phy_update(779, 16, 0x1d74, BIT(0));
        change_reg(FEXTNVM7, BIT(5), 0);
    }
    change_reg(EXTCNF_CTRL, BIT(5), 0);
    return ready;
}

/* e1000_initialize_hw_bits_ich8lan and e1000_init_hw_ich8lan, restricted
 * to Tiger Lake PCH. Keep the queue-zero/one write-back settings identical. */
static void initialize_hw_bits(void)
{
    change_reg(CTRL_EXT, BIT(3), BIT(22) | BIT(20) | BIT(17) | BIT(28));
    uint32_t txdctl = er32(TXDCTL0) & ~0x003f003f;
    txdctl |= BIT(22) | 0x0101001f;
    ew32(TXDCTL0, txdctl);
    ew32(TXDCTL1, txdctl);
    change_reg(TARC0, 0, BIT(23) | BIT(24) | BIT(26) | BIT(27));
    change_reg(TARC1, BIT(28), BIT(24) | BIT(26) | BIT(30) |
               ((er32(TCTL) & BIT(28)) ? 0 : BIT(28)));
    change_reg(RFCTL, 0, BIT(6) | BIT(7) | BIT(15));
    change_reg(PBECCSTS, 0, BIT(16));
    change_reg(CTRL, 0, BIT(19));
    change_reg(GCR, 0x3f, 0);
    change_reg(FFLT_DBG, 0, BIT(12));
}

/* e1000e_disable_pcie_master and e1000_reset_hw_ich8lan. Preserve PHY
 * calibration by resetting the MAC only. Restart PHY negotiation under
 * the firmware semaphore after restoring the MAC. */
int32_t vinix_e1000e_i219_prepare(void)
{
    ew32(IMC, UINT32_MAX);
    ew32(RCTL, 0);
    ew32(TCTL, BIT(3));
    change_reg(CTRL, 0, BIT(2));
    if (!wait_reg(STATUS, BIT(19), 0, 100, 800))
        return -1;
    delay_us(10000);
    if (!acquire_swflag())
        return -2;
    change_reg(CTRL, BIT(31), BIT(26));
    /* A posted read during global PCH reset can hang this controller. */
    delay_us(20000);
    if (!wait_reg(CTRL, BIT(26), 0, 100, 800))
        return -3;
    change_reg(EXTCNF_CTRL, BIT(5), 0);
    ew32(IMC, UINT32_MAX);
    (void)er32(ICR);
    ew32(WUC, 0);
    ew32(PBA, 26);
    change_reg(KABGTXD, 0, 0x00050000);
    initialize_hw_bits();
    if (!wake_phy())
        kprintf("e1000: I219-V could not disable PHY ULP; checking MDIO\n");
    if (!acquire_swflag())
        return -2;
    /* e1000_copper_link_setup_82577 and e1000e_phy_setup_autoneg. */
    bool ready = phy_update(0, 22, 0, BIT(15) | (3u << 10)) &&
                 phy_update(0, 18, 0x0600, 0x0400) &&
                 phy_update(0, 4, 0x0de0, 0x01e0) &&
                 phy_update(0, 9, 0x1b00, BIT(9)) &&
                 phy_update(0, 0, BIT(11) | BIT(10), BIT(12) | BIT(9));
    change_reg(EXTCNF_CTRL, BIT(5), 0);
    change_reg(CTRL, BIT(2) | BIT(11) | BIT(12) | BIT(30), BIT(6));
    return ready ? 0 : -5;
}

void vinix_e1000e_i219_release(void)
{
    change_reg(CTRL_EXT, BIT(28), 0);
    (void)er32(STATUS);
}
