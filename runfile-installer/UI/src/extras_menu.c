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
#include "extras_menu.h"
#include "help_menu.h"
#include "utils.h"


// Extras Menu Setup: the items and descriptions are read from the extras_items and
// extras_items_desc files (like the ROCm menus); the help and done items are added here
static char extrasMenuOps[MAX_MENU_ITEMS][MAX_MENU_ITEM_NAME];
static char extrasMenuDesc[MAX_MENU_ITEMS][MAX_MENU_ITEM_NAME];

static MENU_PROP extrasMenuProps;
static ITEMLIST_PARAMS extrasMenuItems;

void process_extras_menu();

// menu draw
void extras_menu_draw();

MENU_DATA menuExtras = {0};

// Global config pointers (defined in rocm_ui.c)
extern OFFLINE_INSTALL_CONFIG *g_pConfig;
extern ROCM_MENU_CONFIG *g_pRocmConfig;
extern PRE_MENU_CONFIG *g_pPreConfig;
extern EXTRAS_MENU_CONFIG *g_pExtrasConfig;


/**************** Graphics availability ****************************************************************************/

bool graphics_update_availability(void)
{
    char gfxList[LARGE_CHAR_SIZE];
    char tag[SMALL_CHAR_SIZE];
    char bundlePath[DEFAULT_CHAR_SIZE];
    bool bundleExists = false;
    bool multiArch = false;
    bool changed = false;

    clear_str(gfxList);

#ifdef MULTI_ARCH_BUILD
    multiArch = true;
#endif

    // the graphics bundle for this distro is in the installer
    if (get_graphics_bundle_tag(g_pConfig->distroID, g_pConfig->distroVersion, tag, sizeof(tag)))
    {
        snprintf(bundlePath, sizeof(bundlePath), "%s/%s", GRAPHICS_BUNDLE_DIR, tag);
        bundleExists = is_dir_exist(bundlePath);
    }

    // GPUs to check: the selected devices when ROCm is being installed, otherwise the detected GPUs
    if (g_pRocmConfig->install_rocm && strlen(g_pRocmConfig->rocm_device) > 0)
    {
        snprintf(gfxList, sizeof(gfxList), "%s", g_pRocmConfig->rocm_device);
    }
    else if (g_pConfig->gpu_detection.detected)
    {
        for (int i = 0; i < g_pConfig->gpu_detection.num_gpus && i < MAX_GPUS; i++)
        {
            size_t len = strlen(gfxList);
            snprintf(gfxList + len, sizeof(gfxList) - len, "%s%s", (len > 0) ? "," : "",
                     g_pConfig->gpu_detection.gpus[i].gfx_arch);
        }
    }

    g_pExtrasConfig->graphics_block = check_graphics_available(multiArch, g_pConfig->distroID,
                                                               g_pConfig->distroVersion, gfxList, bundleExists);
    g_pExtrasConfig->graphics_available = (g_pExtrasConfig->graphics_block == GRAPHICS_OK);

    // switch the selections off if graphics is not available
    if (!g_pExtrasConfig->graphics_available)
    {
        if (g_pExtrasConfig->install_graphics)
        {
            g_pExtrasConfig->install_graphics = false;
            changed = true;
        }

        if (g_pPreConfig->graphics_deps)
        {
            g_pPreConfig->graphics_deps = false;
            changed = true;
        }
    }

    return changed;
}


const char *graphics_off_reason(void)
{
    // the GPU selection is the only restriction that changes while the UI is running
    if (g_pExtrasConfig->graphics_block == GRAPHICS_BLOCK_INSTINCT_GPU)
    {
        return "Radeon/Ryzen GPUs only.";
    }

    return graphics_block_msg(g_pExtrasConfig->graphics_block);
}


/**************** Extras MENU **********************************************************************************/

void create_extras_menu_window(WINDOW *pMenuWindow)
{
    char *extrasMenuOpsPtrs[MAX_MENU_ITEMS];
    char *extrasMenuDescPtrs[MAX_MENU_ITEMS];
    int i, item_count;

    // Read the item file and descriptions
    item_count = read_menu_items_from_files(EXTRAS_MENU_ITEMS_FILE, EXTRAS_MENU_ITEMDECS_FILE,
                                            extrasMenuOps, extrasMenuDesc);
    if (item_count == 0)
    {
        exit_error("Extras menu items file is empty.");
    }

    if (item_count > MAX_MENU_ITEMS - 3)
    {
        exit_error("Too many extras menu items.");
    }

    i = item_count;

    // Add menu system items - one blank line for spacing before HELP
    strcpy(extrasMenuOps[i], SKIPPABLE_MENU_ITEM);
    strcpy(extrasMenuDesc[i++], SKIPPABLE_MENU_ITEM);

    strcpy(extrasMenuOps[i], "<HELP>");
    strcpy(extrasMenuDesc[i++], DEFAULT_VERBOSE_HELP_WINDOW_MSG);

    strcpy(extrasMenuOps[i], "<DONE>");
    strcpy(extrasMenuDesc[i++], "Exit to Main Menu");

    for (int j = 0; j < MAX_MENU_ITEMS; j++)
    {
        extrasMenuOpsPtrs[j] = extrasMenuOps[j];
        extrasMenuDescPtrs[j] = extrasMenuDesc[j];
    }

    int numItems = i + 1;  // +1 for consistency with static arrays that include the NULL terminator

    extrasMenuProps = (MENU_PROP) {
        .pMenuTitle = "Extras Options",
        .pMenuControlMsg = "<DONE> to exit : Enter key to toggle selection",
        .numLines = numItems - 1,
        .numCols = MAX_MENU_ITEM_COLS,
        .starty = EXTRAS_MENU_ITEM_START_Y,
        .startx = EXTRAS_MENU_ITEM_START_X,
        .numItems = numItems
    };

    extrasMenuItems = (ITEMLIST_PARAMS) {
        .numItems           = numItems,
        .pItemListTitle     = "Settings:",
        .pItemListChoices   = extrasMenuOpsPtrs,
        .pItemListDesp      = extrasMenuDescPtrs
    };

    // Create the extras options menu
    create_menu(&menuExtras, pMenuWindow, &extrasMenuProps, &extrasMenuItems, g_pConfig);

    // Create help menu
    create_help_menu_window(&menuExtras, EXTRAS_MENU_HELP_TITLE, EXTRAS_MENU_HELP_FILE);

    // Set pointer to draw menu function when window is resized
    menuExtras.drawMenuFunc = extras_menu_draw;

    // Set user pointers for 'ENTER' events
    set_menu_userptr(menuExtras.pMenu, process_extras_menu);

    // set items to non-selectable: grey (blue) is used for the unselectable items
    set_menu_grey(menuExtras.pMenu, BLUE);
    menu_set_item_select(&menuExtras, menuExtras.itemList[0].numItems - 4, false);    // space before help

    // graphics starts off (greyed out until it is known to be available)
    g_pExtrasConfig->install_graphics = false;
    graphics_update_availability();
    menu_set_item_select(&menuExtras, EXTRAS_MENU_ITEM_GRAPHICS_INDEX, g_pExtrasConfig->graphics_available);
}

void destroy_extras_menu_window()
{
    destroy_help_menu(&menuExtras);
    destroy_menu(&menuExtras);
}

void extras_menu_draw()
{
    // grey out the graphics item if it is not available (blue = unselectable)
    menu_set_item_select(&menuExtras, EXTRAS_MENU_ITEM_GRAPHICS_INDEX, g_pExtrasConfig->graphics_available);

    menu_draw(&menuExtras);

    menu_info_draw_bool(&menuExtras, EXTRAS_MENU_ITEM_GRAPHICS_ROW, EXTRAS_MENU_FORM_COL, g_pExtrasConfig->install_graphics);

    // No "not available" message here: the restrictions (Radeon/Ryzen, supported distros) are in the
    // item description, so Instinct/other users are not shown a warning about something they do not use
}

void do_extras_menu()
{
    MENU *pMenu = menuExtras.pMenu;

    // the GPU selection (ROCm menu) may have changed since the last visit
    bool switchedOff = graphics_update_availability();

    wclear(menuExtras.pMenuWindow);

    // draw the extras menu contents
    extras_menu_draw();

    if (switchedOff)
    {
        print_menu_warning_msg(&menuExtras, "Graphics install turned off: %s", graphics_off_reason());
    }

    // extras menu loop
    menu_loop(&menuExtras);

    unpost_menu(pMenu);
}

// process "ENTER" key events from the Extras menu
void process_extras_menu()
{
    MENU *pMenu = menuExtras.pMenu;
    ITEM *pCurrentItem = current_item(pMenu);

    int index = item_index(pCurrentItem);

    DEBUG_UI_MSG(&menuExtras, "extras menu: item %d", index);

    bool isSelectable = item_opts(pCurrentItem) == O_SELECTABLE;

    if (isSelectable)
    {
        if (index == EXTRAS_MENU_ITEM_GRAPHICS_INDEX && g_pExtrasConfig->graphics_available)
        {
            g_pExtrasConfig->install_graphics = !g_pExtrasConfig->install_graphics;
            menu_info_draw_bool(&menuExtras, EXTRAS_MENU_ITEM_GRAPHICS_ROW, EXTRAS_MENU_FORM_COL, g_pExtrasConfig->install_graphics);
        }
    }

    extras_menu_draw();
}
