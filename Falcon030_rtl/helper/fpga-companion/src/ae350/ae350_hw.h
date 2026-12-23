/* ae350_hw.h - AE350-only helpers of the FPGA-Companion port (mcu_hw.c).
   FPGA-Companion: Till Harbaum and the MiSTle-Dev contributors, Apache-2.0. */
#ifndef AE350_HW_H
#define AE350_HW_H
#include <stdint.h>

void ae350_rx_poll(void);
int  ae350_getc_nb(void);
void ae350_putc(char c);
void ae350_puts(const char *s);

int  mcu_hw_irq_pending(void);
unsigned ae350_msr(void);
int  ae350_link_up(void);
unsigned ae350_spi_div(void);
void ae350_spi_set_div(unsigned d);
uint32_t ae350_cycles_per_ms(void);
int  ae350_tick_source(void);

/* binary upload support (bput, console.c) */
void ae350_rx_keep_nul(int on);
unsigned ae350_rx_errors(void);
void ae350_uart_set(unsigned osc, unsigned div);
void ae350_uart_default(void);
void ae350_rx_flush(void);
void ae350_putc_raw(unsigned char c);
void ae350_tx_flush(void);

/* console.c */
void console_init(void);
void console_poll(void);

/* usb.c: fabric USB host reports (ST_HELPER_USB) -> hid.c */
void usb_init(void);
void usb_poll(void);
void usb_status(void);

/* usbh_hid.c: the USB host stack on the fabric host engine (first USB-A port) */
int  usbh_stack_init(void);
void usbh_stack_poll(void);
void usbh_stack_pause(int on);
int  usbh_stack_running(void);
void usbh_stack_status(void);
void usbh_log_print(void);

#endif
