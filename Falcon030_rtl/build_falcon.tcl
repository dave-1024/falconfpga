# Falcon030 v1, Console 138K, Gowin V1.9.12.03 only. device_version C. Replicate on.
# Run from the worktree root: gw_sh Falcon030_rtl/build_falcon.tcl
# Originally based on Atarist_030_wip/build_st_helper.tcl. This folder is self-contained:
# CPU, peripherals, board support and helper HDL are local copies under hdl/.
# No seed sweeps, no relaxed constraints.
# timing_pairs must pass; clk_cpu030 floor 16 MHz. Output: impl/pnr/falcon.fs.
#
# falcon_top.sv + falcon_soc.v are in. HDMI is scanout -> hdmi_640 (own 25.2 MHz
# PLL). Helper SPI/sysctrl/sd_card/HID are in the top; TOS ROM is image 4,
# floppy A: is image 0. MFP/ACIA/IKBD/FDC/falcon_pbus are in falcon_soc.
# SDC: Falcon030_rtl/hdl/top/falcon.sdc (not the ST helper SDC).
# jt49/ and gstmcu/ are local copies for later sound work; they are not in this file list.

set F  "Falcon030_rtl"

set fh [open $F/hdl/tang/console138k/build_sel.vh w]
puts $fh "`define FALCON"
puts $fh "`define ST_HELPER"
puts $fh "`define ST_HELPER_USB"
puts $fh "`define ST_HELPER_OSD"
# HG-1 debug only: FALCON_HELPER_GATE=1 freezes helper HID inputs 2 s after each mouse-button edge
if {[info exists ::env(FALCON_HELPER_GATE)] && $::env(FALCON_HELPER_GATE) eq "1"} { puts $fh "`define FALCON_HELPER_GATE" }
# The DSP56001 is built in by default (DSP_ENABLE). FALCON_DSP=0 builds the Falcon without it (the old, DSP-free core).
set DSP 1
if {[info exists ::env(FALCON_DSP)] && $::env(FALCON_DSP) eq "0"} { set DSP 0 }
if {$DSP} { puts $fh "`define DSP_ENABLE" }
# BLI-110: the MC68882 (hdl/fpu) is built in by default here (FPU_ENABLE); FALCON_FPU=0 leaves it out.
set FPU 1
if {[info exists ::env(FALCON_FPU)] && $::env(FALCON_FPU) eq "0"} { set FPU 0 }
if {$FPU} { puts $fh "`define FPU_ENABLE" }
# no TTRAM (v1), no ST chipset, no 68000, no GSTMCU
# margin-clean: diagnostics that are OFF by default (they only cost routing, not features). Set to 1 to rebuild them:
#   FALCON_SD_WRITE_DEBUG=1  sd_card write ring + counters (helper console sdwlog / sdstate / sdrw)
#   FALCON_PLL_WDOG_MSG=1    pll_wdog "P..." status line on U15 while the main PLL is unlocked
#   FALCON_LOADER_FLAGS=1    the 12 loader status dots on the boot tray (+ loader_status[31:16] in the helper port status)
#   FALCON_DEBUG_EXTRAS=1    all three
set DBGX 0
if {[info exists ::env(FALCON_DEBUG_EXTRAS)] && $::env(FALCON_DEBUG_EXTRAS) eq "1"} { set DBGX 1 }
foreach {ev def} {FALCON_SD_WRITE_DEBUG SD_WRITE_DEBUG FALCON_PLL_WDOG_MSG PLL_WDOG_MSG FALCON_LOADER_FLAGS LOADER_FLAGS} {
  if {$DBGX || ([info exists ::env($ev)] && $::env($ev) eq "1")} { puts $fh "`define $def" }
}
close $fh

set_device GW5AST-LV138PG484AC1/I0 -device_version C

# Falcon fabric
add_file $F/hdl/top/falcon_top.sv
add_file $F/hdl/top/falcon_soc.v
add_file $F/hdl/top/falcon_core.v
add_file $F/hdl/top/falcon_irq_latch.v
add_file $F/hdl/top/tos_loader.v
add_file $F/hdl/top/tos_mount_latch.v
add_file $F/hdl/bus/falcon_bus.v
add_file $F/hdl/bus/falcon_blt_port.v
add_file $F/hdl/bus/falcon_pbus.v
add_file $F/hdl/bus/falcon_sdram_fast.v
add_file $F/hdl/video/videl_regs.v
add_file $F/hdl/video/falcon_videl_geom.v   ;# BLI-55: picture geometry/centring (feeds falcon_scanout geom_*)
add_file $F/hdl/video/falcon_sdp_ram.v
add_file $F/hdl/video/falcon_fb_base_x.v
add_file $F/hdl/video/falcon_scanout.v
add_file $F/hdl/video/falcon_ddr3_fb.v
add_file $F/hdl/video/falcon_videl_timing.v
add_file $F/hdl/video/falcon_dbg_hud.v
add_file $F/hdl/peri/falcon_io.v
add_file $F/hdl/peri/falcon_jpad_ctl.v
add_file $F/hdl/peri/falcon_nvram.v
add_file $F/hdl/peri/falcon_ym.v
add_file $F/hdl/peri/falcon_dmasnd.v
add_file $F/hdl/peri/falcon_scsi.v
add_file $F/hdl/peri/falcon_ide.v
# BLI-35: JT49 (José Tejada, GPL-3.0-or-later) for the YM2149 sound
add_file $F/hdl/jt49/jt49.v
add_file $F/hdl/jt49/jt49_cen.v
add_file $F/hdl/jt49/jt49_div.v
add_file $F/hdl/jt49/jt49_eg.v
add_file $F/hdl/jt49/jt49_exp.v
add_file $F/hdl/jt49/jt49_noise.v
add_file $F/hdl/jt49/filter/jt49_dcrm2.v
add_file $F/hdl/peri/falcon_fdc.v
add_file $F/hdl/peri/falcon_blitter.v
if {$DSP} {
  foreach f {falcon_dsp dsp56_top dsp56_core dsp56_alu dsp56_phase dsp56_porta dsp56_hi dsp56_u44 dsp56_ssi_pins dsp56_sci} {
    add_file $F/hdl/dsp/$f.v
  }
  # dsp56_core $readmemh: bare names when DSP_ENABLE is seen in that unit, else rtl/...; both relative to the gw_sh
  # cwd (as falcon_xml.hex), so put the ROM images in both places.
  file mkdir rtl
  foreach h {dsp56_xrom.hex dsp56_yrom.hex} {
    file copy -force $F/hdl/dsp/$h $h
    file copy -force $F/hdl/dsp/$h rtl/$h
  }
}
if {$FPU} {
  foreach f {fpu68882_top fpu68882_cir fpu68882_core fpu68882_alu fpu68882_mul fpu68882_rom} { add_file $F/hdl/fpu/$f.v }
  # fpu68882_rom.v $readmemh: bare names, relative to the gw_sh cwd (as the DSP ROMs / falcon_xml.hex)
  foreach h {fpu68882_ucode.hex fpu68882_const.hex} { file copy -force $F/hdl/fpu/$h $h }
}
add_file $F/osd/falcon_xml.hex
# sysctrl.v $readmemh("falcon_xml.hex") searches the gw_sh cwd, not add_file's
# path. 85ca498: WARN EX3988, empty XML ROM, helper config[0]=00.
file copy -force $F/osd/falcon_xml.hex falcon_xml.hex


# WF68K30L (local copy under hdl/cpu030)
add_file $F/hdl/cpu030/wf68k30L_pkg.vhd
add_file $F/hdl/cpu030/wf68k30L_cpseq.vhd
add_file $F/hdl/cpu030/wf68k30L_address_registers.vhd
add_file $F/hdl/cpu030/wf68k30L_alu.vhd
add_file $F/hdl/cpu030/wf68k30L_bus_interface.vhd
add_file $F/hdl/cpu030/wf68k30L_control.vhd
add_file $F/hdl/cpu030/wf68k30L_data_registers.vhd
add_file $F/hdl/cpu030/wf68k30L_exception_handler.vhd
add_file $F/hdl/cpu030/wf68k30L_opcode_decoder.vhd
add_file $F/hdl/cpu030/wf68k30L_icache.vhd
add_file $F/hdl/cpu030/wf68k30L_dcache.vhd
add_file $F/hdl/cpu030/wf68k30L_mmu.vhd
add_file $F/hdl/cpu030/wf68k30L_top.vhd

# Peripherals (local copies, originally from the ST core)
add_file $F/hdl/atarist/acia.v
add_file $F/hdl/atarist/stBlitter.sv
add_file $F/hdl/atarist/dma.v
add_file $F/hdl/atarist/io_fifo.v
add_file $F/hdl/atarist/mfp.v
add_file $F/hdl/atarist/mfp_hbit16.v
add_file $F/hdl/atarist/mfp_srff16.v
add_file $F/hdl/atarist/mfp_timer.v
add_file $F/hdl/fdc1772/fdc1772.v
add_file $F/hdl/fdc1772/floppy.v
add_file $F/hdl/ikbd/hd63701/HD63701.v
add_file $F/hdl/ikbd/hd63701/HD63701_ALU.v
add_file $F/hdl/ikbd/hd63701/HD63701_CORE.v
add_file $F/hdl/ikbd/hd63701/HD63701_EXEC.v
add_file $F/hdl/ikbd/hd63701/HD63701_MCODE.i
add_file $F/hdl/ikbd/hd63701/HD63701_MCROM.v
add_file $F/hdl/ikbd/hd63701/HD63701_SEQ.v
add_file $F/hdl/ikbd/hd63701/HD63701_defs.i
add_file $F/hdl/ikbd/ikbd.sv
add_file $F/hdl/ikbd/rom/MCU_BIROM.v
add_file $F/hdl/ikbd/rom/ikbd.hex
# MCU_BIROM.v $readmemh("ikbd.hex"): earlier builds found it next to MCU_BIROM.v (no EX3988),
# but copy it into the gw_sh cwd too, as for falcon_xml.hex, so the HD63701 ROM is never empty.
file copy -force $F/hdl/ikbd/rom/ikbd.hex ikbd.hex

# HDMI, SDRAM, helper HDL, PLL, SD (local copies; same board pins as the ST helper image)
add_file $F/hdl/hdmi/audio_clock_regeneration_packet.sv
add_file $F/hdl/hdmi/audio_info_frame.sv
add_file $F/hdl/hdmi/audio_sample_packet.sv
add_file $F/hdl/hdmi/auxiliary_video_information_info_frame.sv
add_file $F/hdl/hdmi/hdmi.sv
add_file $F/hdl/hdmi/packet_assembler.sv
add_file $F/hdl/hdmi/packet_picker.sv
add_file $F/hdl/hdmi/serializer.sv
add_file $F/hdl/hdmi/source_product_description_info_frame.sv
add_file $F/hdl/hdmi/tmds_channel.sv
add_file $F/hdl/misc/dualshock2.v
add_file $F/hdl/misc/hid.v
add_file $F/hdl/misc/mcu_spi.v
add_file $F/hdl/misc/falcon_osd_hdmi.v
add_file $F/hdl/misc/sd_card.v
add_file $F/hdl/misc/sd_rw.v
add_file $F/hdl/misc/sdcmd_ctrl.v
add_file $F/hdl/misc/sysctrl.v
add_file $F/hdl/misc/floppy_click.v
add_file $F/hdl/misc/atarist_keymap.v   ;# defines module keymap (instantiated by hid.v), despite the file name
# SDR-1: sdram.v (32 MHz) replaced by hdl/bus/falcon_sdram_fast.v (80 MHz)
add_file $F/hdl/tang/mega138kpro/gowin_dpb/fdc_dpram.v
add_file $F/hdl/tang/mega138kpro/gowin_dpb/sector_dpram.v
add_file $F/hdl/tang/console138k/gowin_pll/pll_160m.v
add_file $F/hdl/tang/console138k/gowin_pll/pll_160m_mod.v
add_file $F/hdl/tang/console138k/pll_init.v
add_file $F/hdl/tang/console138k/pll_wdog.v
add_file $F/hdl/tang/console138k/flash_unstick.v
add_file $F/hdl/tang/console138k/reset_sync.v
add_file $F/hdl/helper/key_debounce.v
add_file $F/hdl/helper/gowin_pll_ae350/gowin_pll_ae350.v
add_file $F/hdl/helper/gowin_pll_ae350/gowin_pll_ae350_mod.v
add_file $F/hdl/helper/gowin_pll_ddr3/gowin_pll_ddr3.v
add_file $F/hdl/helper/gowin_pll_ddr3/gowin_pll_ddr3_mod.v
add_file $F/hdl/helper/riscv_ae350_soc/riscv_ae350_soc.v
add_file $F/hdl/tang/console138k/gowin_pll_hdmi/gowin_pll_hdmi.v
add_file $F/hdl/tang/console138k/gowin_pll_hdmi/gowin_pll_hdmi_mod.v
add_file $F/hdl/tang/console138k/hdmi_640.sv
add_file $F/hdl/tang/console138k/st_helper_ctrl.v
add_file $F/hdl/tang/console138k/st_helper_mailbox.v
add_file $F/hdl/tang/console138k/st_helper_mculink.v
add_file $F/hdl/tang/console138k/st_helper_usb.v
add_file $F/hdl/tang/console138k/usb_hid_host.v
add_file $F/hdl/tang/console138k/st_helper_usbh.v
add_file $F/hdl/tang/console138k/gowin_pll_usb48/gowin_pll_usb48.v
add_file $F/hdl/tang/console138k/gowin_pll_usb48/gowin_pll_usb48_mod.v
add_file $F/hdl/usbh/usbh_sie.v
add_file $F/hdl/usbh/usbh_tx.v
add_file $F/hdl/usbh/usbh_rx.v
add_file $F/hdl/tang/console138k/usb_hid_host_rom.hex
if {$DSP} {
  # DSP builds only (the default). Main's .cst is copied unchanged into dsp_build.cst and the
  # DSP placement region (hdl/dsp/dsp_region.cst) is appended, so main's constraints file is never edited.
  set ofh [open dsp_build.cst w]
  set ifh [open $F/hdl/tang/console138k/atarist_st_helper.cst r]; puts -nonewline $ofh [read $ifh]; close $ifh
  set ifh [open $F/hdl/dsp/dsp_region.cst r]; puts -nonewline $ofh "\n[read $ifh]"; close $ifh
  close $ofh
  add_file dsp_build.cst
} else {
  add_file $F/hdl/tang/console138k/atarist_st_helper.cst
}
add_file $F/hdl/top/falcon.sdc

set_option -synthesis_tool gowinsynthesis
set_option -output_base_name falcon
set_option -verilog_std sysv2017
set_option -top_module top
set_option -use_mspi_as_gpio 1
set_option -use_sspi_as_gpio 1
set_option -use_done_as_gpio 1
set_option -use_cpu_as_gpio 1
set_option -use_ready_as_gpio 1
set_option -use_jtag_as_gpio 1
set_option -use_mode_as_gpio 0
set_option -use_i2c_as_gpio 0
set_option -print_all_synthesis_warning 0
set_option -show_all_warn 1
set_option -rw_check_on_ram 0
set_option -user_code 00000002
set_option -bit_compress 0
set_option -multi_boot 0
set_option -mspi_jump 0
set_option -turn_off_bg 0
set_option -vccx 1.8
set_option -vcc 0.9
set_option -power_on_reset_monitor 1
set_option -timing_driven 1
set_option -cst_warn_to_error 1
set_option -rpt_auto_place_io_info 1
set_option -convert_sdp32_36_to_sdp16_18 1
set_option -correct_hold_violation 1
# DSP builds (the default) use place_option 1 (2 never routed; 3 is for the DSP-free build) unless FALCON_PLACE_OPT overrides.
if {[info exists ::env(FALCON_PLACE_OPT)]} { set PO $::env(FALCON_PLACE_OPT) } elseif {$DSP} { set PO 1 } else { set PO 3 }
set_option -place_option $PO
set_option -route_option 0
set_option -loading_rate 70.000
set_option -ireg_in_iob 1
set_option -oreg_in_iob 1
set_option -ioreg_in_iob 1
set_option -bit_crc_check 1
set_option -bit_security 1
set_option -bit_incl_bsram_init 1
set_option -bg_programming off
set_option -hotboot 0
set_option -program_done_bypass 0
set_option -wakeup_mode 0
set_option -serdesRetiming 0
set_option -enable_dsrm 0
set_option -disable_io_insertion 0
set_option -looplimit 2000
set_option -co-place_io_registers 0
set_option -replicate_resources 1
set_option -show_init_in_vo 0
# Pass 141f: output-only post-route netlist + SDF, to time the routed design off-tool (no SDC change).
set_option -gen_posp 1
set_option -gen_sdf 1
set_option -gen_verilog_sim_netlist 1

# Linserver V1.9.12.03 board build (timing_pairs must pass).
run all
