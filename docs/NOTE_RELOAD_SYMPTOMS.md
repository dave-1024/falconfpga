> **Historical (28 Oct 2026, ST core).** This note is about the retired ST/STE 68030 core in
> `Atarist_030_wip/` (now in the archive zip in `Historic_retired_workbench/`), not the current Falcon core. Falcon TOS is loaded from the SD card, not
> from flash at 0x500000. For current Falcon build and flash steps, see
> [`Falcon030_rtl/BUILD.md`](../Falcon030_rtl/BUILD.md) on `main`.

# Note for main users: black screen / silent serial after reflashing (28 Oct 2026)

**Symptoms (seen on main and on pmmu):** after flashing or reloading the FPGA without unplugging the board you get a black screen, LEDs
yellow + purple, no text from the helper serial port, and possibly a TOS error.

**Likely cause:** main's ST flash reader (`hdl/tang/console60k/flash_dspi.v`, identical on main and pmmu) leaves the SPI flash in dual-I/O
*continuous read* mode. A JTAG reload resets the FPGA, not the flash, so on the next start the AE350 helper's boot loader is misread
and the helper never comes up. Since the helper also owns the OSD and the companion link, the board looks dead. A power cycle resets the flash.
(Proven on the pmmu board, 28 Oct: alive tests, then verify-then-load. See [HELPER_SILENCE.md](HELPER_SILENCE.md).)

**Workaround (no code change):** after programming, do one read-only flash operation before the design starts, for example a verify:
`programmer_cli -d GW5AST-138C --location <loc> --run 66 --fsFile <the .fs you just flashed>`, then `--run 2 --fsFile <same .fs>`
(SRAM load), or just unplug and replug the board. Do not bulk-erase. TOS (0x500000) and the helper firmware (0x600000) do not need rewriting.

**Fix (F70, on main since 28 Oct 2026; merged with the PMMU work on 31 Oct):** `hdl/tang/console138k/flash_unstick.v` (in `Atarist_030_wip/`). Before the AE350 is released, the fabric sends the
mode-bit exit and 0x66/0x99 to the flash, so a reload without a power cycle boots the helper again. With older builds use the workaround above. The Falcon core carries the same fix (`Falcon030_rtl/hdl/tang/console138k/flash_unstick.v`, used by `build_falcon.tcl`).

**Other notes from the comparison:**
- The USB serial deregistering seen on the friend's Linux box is a host driver problem there (Windows is fine), not the design.
- **PR1014 "generic routing for clock clk_d":** there is no `clk_d` net in main's HDL. It is very likely the known PR1014 for the 50 MHz pad -> DCE
  hop (`clk_g`, documented in ST_HELPER.md / TODO.md item 7), so it is benign. Worth confirming in the friend's log which net it names.
- **TOS 256K error:** main's flash layout expects TOS at 0x500000. A 256K image is fine for TOS 2.06; an error right after a reload is consistent
  with the flash-mode problem above (the reader sees garbage) and should go away with the verify-then-load workaround or a replug.
