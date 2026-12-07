/* ************************************************************************
 * Copyright (C) 2024-2026 Advanced Micro Devices, Inc. All rights reserved.
 *
 * Permission is hereby granted, free of charge, to any person obtaining a copy
 * of this software and associated documentation files (the "Software"), to deal
 * in the Software without restriction, including without limitation the rights
 * to use, copy, modify, merge, publish, distribute, sublicense, and/or sell cop-
 * ies of the Software, and to permit persons to whom the Software is furnished
 * to do so, subject to the following conditions:
 *
 * The above copyright notice and this permission notice shall be included in all
 * copies or substantial portions of the Software.
 *
 * THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IM-
 * PLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS
 * FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR
 * COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER
 * IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNE-
 * CTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.
 *
 * ************************************************************************ */
#ifndef _EXTRAS_MENU_H
#define _EXTRAS_MENU_H

#include "menu_data.h"

#define EXTRAS_MENU_ITEM_START_Y    5   // minimum starting y/row
#define EXTRAS_MENU_ITEM_START_X    1   // minimum starting x/col

#define EXTRAS_MENU_FORM_COL        24  // column of the yes/no values

// Extras menu items/description/help files (read like the ROCm menus)
#define EXTRAS_MENU_ITEMS_FILE          "./UI/rocm_menus/extras_items"
#define EXTRAS_MENU_ITEMDECS_FILE       "./UI/rocm_menus/extras_items_desc"
#define EXTRAS_MENU_HELP_TITLE          "Extras Options Help"
#define EXTRAS_MENU_HELP_FILE           "./UI/rocm_menus/extras_help"

// menu item indices (position in the extras_items file)
#define EXTRAS_MENU_ITEM_GRAPHICS_INDEX     0

// menu item rows
#define EXTRAS_MENU_ITEM_GRAPHICS_ROW       EXTRAS_MENU_ITEM_START_Y

// graphics (amdgpu-lib) bundle location in the installer
#define GRAPHICS_BUNDLE_DIR         "./component-graphics"


void create_extras_menu_window(WINDOW *pMenuWindow);
void destroy_extras_menu_window();
void do_extras_menu();

// Re-evaluate if the graphics install is available from the current configuration (build, distro,
// graphics bundle, selected/detected GPUs). Switches the graphics selections (extras menu and the
// pre-install graphics dependencies) off if graphics is no longer available.
// Returns true if a selection was switched off.
bool graphics_update_availability(void);

// Short reason (fits the message row) used when a selection was switched off
const char *graphics_off_reason(void);

#endif // _EXTRAS_MENU_H
