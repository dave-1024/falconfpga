/* stubs.c - what hid.c, hidparser.c and ps2helper.c need from the rest of the companion
   (menu, OSD, ini file) in the native test: no menu on screen, F12 as the menu key. */
#include <stdbool.h>
#include <stdint.h>

int  test_menu_events;
int  inifile_option_get(int id) { return id == 0 ? 0x45 : 0; }
bool osd_is_visible(void) { return false; }
void menu_notify(unsigned long msg) { (void)msg; test_menu_events++; }
void menu_joystick_state(unsigned char state) { (void)state; }
