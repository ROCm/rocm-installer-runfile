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
#include "pre_menu.h"
#include "help_menu.h"
#include "extras_menu.h"
#include "utils.h"


// Pre Install Menu Setup
char *preMenuOps[] = {
    "ROCm     [ ]",
    "Driver   [ ]",
    "Graphics [ ]",
    SKIPPABLE_MENU_ITEM,
    "    Display  Dependencies",
    "    Validate Dependencies",
    "    Install  Dependencies",
    SKIPPABLE_MENU_ITEM,
    "<HELP>",
    "<DONE>",
    (char*)NULL,
};

char *preMenuDesc[] = {
    "Select for ROCm dependencies.",
    "Select for amdgpu dependencies.",
    "Select graphics deps. Radeon/Ryzen only; Ubuntu 24.04/26.04, RHEL 9/10.",
    " ",
    "Display a list of all required dependencies.",
    "Validate required dependencies.",
    "Install required dependencies.",
    " ",
    DEFAULT_VERBOSE_HELP_WINDOW_MSG,
    "Exit to Main Menu",
    (char*)NULL,
};


MENU_PROP preMenuProps = {
    .pMenuTitle = "Pre-Install Configuration",
    .pMenuControlMsg = "<DONE> to exit : Enter key to select or toggle",
    .numLines = ARRAY_SIZE(preMenuOps) - 1,
    .numCols = MAX_MENU_ITEM_COLS,
    .starty = PRE_MENU_ITEM_START_Y,
    .startx = PRE_MENU_ITEM_START_X,
    .numItems = ARRAY_SIZE(preMenuOps)
};

ITEMLIST_PARAMS preMenuItems = {
    .numItems           = (ARRAY_SIZE(preMenuOps)),
    .pItemListTitle     = "Settings:",
    .pItemListChoices   = preMenuOps,
    .pItemListDesp      = preMenuDesc
};

void process_pre_menu();
void process_item();

// menu draw
void pre_menu_toggle_grey_items(bool enable);
void pre_menu_draw();
void draw_deps_selections();

MENU_DATA menuPre = {0};

// Global config pointers (defined in rocm_ui.c)
extern OFFLINE_INSTALL_CONFIG *g_pConfig;
extern PRE_MENU_CONFIG *g_pPreConfig;
extern EXTRAS_MENU_CONFIG *g_pExtrasConfig;


/**************** Pre-install MENU **********************************************************************************/

void create_pre_menu_window(WINDOW *pMenuWindow)
{
    // Create the pre install options menu
    create_menu(&menuPre, pMenuWindow, &preMenuProps, &preMenuItems, g_pConfig);

    // Create help menu
    create_help_menu_window(&menuPre, PRE_MENU_HELP_TITLE, PRE_MENU_HELP_FILE);

    // Set pointer to draw menu function when window is resized
    menuPre.drawMenuFunc = pre_menu_draw;

    // Set user pointers for "item" event
    for (int i = 0; i < menuPre.itemList[0].numItems - 1; ++i)
    {
        set_item_userptr(menuPre.itemList[0].items[i], process_item);
    }

    // Set user pointers for 'ENTER' events
    set_menu_userptr(menuPre.pMenu, process_pre_menu);

    // set items to non-selectable
    set_menu_grey(menuPre.pMenu, BLUE);
    menu_set_item_select(&menuPre, menuPre.itemList[0].numItems - 4, false);    // space before help
    pre_menu_toggle_grey_items(false);
}

void destroy_pre_menu_window()
{
    destroy_help_menu(&menuPre);
    destroy_menu(&menuPre);
}

void pre_menu_toggle_grey_items(bool enable)
{
    if (enable)
    {
        // enable all deps fields
        menu_set_item_select(&menuPre, PRE_MENU_ITEM_DEPS_LIST_INDEX, true);
        menu_set_item_select(&menuPre, PRE_MENU_ITEM_DEPS_VALIDATE_INDEX, true);
        menu_set_item_select(&menuPre, PRE_MENU_ITEM_DEPS_INSTALL_INDEX, true);
    }
    else
    {
        // disable all deps fields
        menu_set_item_select(&menuPre, PRE_MENU_ITEM_DEPS_LIST_INDEX, false);
        menu_set_item_select(&menuPre, PRE_MENU_ITEM_DEPS_VALIDATE_INDEX, false);
        menu_set_item_select(&menuPre, PRE_MENU_ITEM_DEPS_INSTALL_INDEX, false);
    }

    // clear the msg on toggle
    clear_menu_msg(&menuPre);
}

void draw_deps_selections()
{
    WINDOW *pWin = menuPre.pMenuWindow;

    if (g_pPreConfig->rocm_deps)
    {
        mvwprintw(pWin, PRE_MENU_ITEM_START_Y+0, PRE_MENU_ITEM_START_X+13, "%s", "X");
    }
    else
    {
        mvwprintw(pWin, PRE_MENU_ITEM_START_Y+0, PRE_MENU_ITEM_START_X+13, "%s", " ");
    }

    if (g_pPreConfig->driver_deps)
    {
        mvwprintw(pWin, PRE_MENU_ITEM_START_Y+1, PRE_MENU_ITEM_START_X+13, "%s", "X");
    }
    else
    {
        mvwprintw(pWin, PRE_MENU_ITEM_START_Y+1, PRE_MENU_ITEM_START_X+13, "%s", " ");
    }

    if (g_pPreConfig->graphics_deps)
    {
        mvwprintw(pWin, PRE_MENU_ITEM_START_Y+2, PRE_MENU_ITEM_START_X+13, "%s", "X");
    }
    else
    {
        mvwprintw(pWin, PRE_MENU_ITEM_START_Y+2, PRE_MENU_ITEM_START_X+13, "%s", " ");
    }
}

void draw_oem_kernel_info()
{
    WINDOW *pWin = menuPre.pMenuWindow;

    // Only for machines with a Ryzen APU (any detected GPU in the Ryzen APU list)
    if (!g_pConfig->gpu_detection.is_ryzen_apu)
    {
        return;
    }

    bool is_ubuntu_2404 = (strcmp(g_pConfig->distroID, "ubuntu") == 0 &&
                           strcmp(g_pConfig->distroVersion, "24.04") == 0);

    int info_y = WIN_NUM_LINES - 7;  // Position above bottom of window

    // Clear the message area first (use spaces to avoid clearing box border)
    mvwprintw(pWin, info_y, 3, "%*s", WIN_WIDTH_COLS - 5, "");
    mvwprintw(pWin, info_y+1, 3, "%*s", WIN_WIDTH_COLS - 5, "");

    // The OEM kernel is only added on Ubuntu 24.04 (nothing is said on other systems)
    if (is_ubuntu_2404 && g_pPreConfig->rocm_deps)
    {
        wattron(pWin, GREEN);
        mvwprintw(pWin, info_y, 3, "Ryzen APU: OEM kernel linux-oem-24.04d added to ROCm dependencies.");
        wattroff(pWin, GREEN);
    }

    // Ryzen APUs use the in-box driver: the installer asks before installing amdgpu
    if (g_pPreConfig->driver_deps)
    {
        wattron(pWin, YELLOW);
        mvwprintw(pWin, info_y+1, 3, "WARNING: Ryzen APU uses the in-box driver (amdgpu not recommended).");
        wattroff(pWin, YELLOW);
    }
}

void pre_menu_draw()
{
    WINDOW *pWin = menuPre.pMenuWindow;

    char depsPath[LARGE_CHAR_SIZE];
    char cwd[512];

    getcwd(cwd, sizeof(cwd));
    sprintf(depsPath, "%s/%s", cwd, DEPS_OUT_FILE);

    wattron(pWin, WHITE | A_BOLD);
    mvwprintw(pWin, 5, 3, "%s", "Dependencies");
    wattroff(pWin, WHITE | A_BOLD);

    wattron(pWin, A_BOLD);

    if(access(depsPath, F_OK) != -1)
    {
        mvwprintw(pWin, DEP_FILE_Y, DEP_FILE_X, "File: %s", depsPath);
    }
    else
    {
        mvwprintw(pWin, DEP_FILE_Y, DEP_FILE_X, "File: ");
    }

    wattroff(pWin, A_BOLD);

    // grey out the graphics dependencies item if graphics is not available (blue = unselectable)
    menu_set_item_select(&menuPre, PRE_MENU_ITEM_DEPS_GRAPHICS_INDEX, g_pExtrasConfig->graphics_available);

    menu_draw(&menuPre);

    draw_deps_selections();

    draw_oem_kernel_info();
}

void do_pre_menu()
{
    MENU *pMenu = menuPre.pMenu;

    // the GPU selection (ROCm menu) may have changed since the last visit
    bool graphicsSwitchedOff = graphics_update_availability();

    // clear the content of the window
    wclear(menuPre.pMenuWindow);

    // draw the pre install menu contents
    pre_menu_draw();

    if (graphicsSwitchedOff)
    {
        print_menu_warning_msg(&menuPre, "Graphics dependencies turned off: %s", graphics_off_reason());
    }

    // pre install menu loop
    menu_loop(&menuPre);

    unpost_menu(pMenu);
}

void draw_logs_path(WINDOW *pWin)
{
    char cwd[512];
    getcwd(cwd, sizeof(cwd));

    mvwprintw(pWin, DEP_FILE_Y, DEP_FILE_X, "Install logs:   ");
    wattron(pWin, A_BOLD);
    mvwprintw(pWin, DEP_FILE_Y+1, DEP_FILE_X, "%s/%s", cwd, LOG_FILE_DIR);
    wattroff(pWin, A_BOLD);
}

void draw_window_title(WINDOW *pWin, char *pTitle)
{
    float temp = (WIN_WIDTH_COLS - strlen(pTitle))/ 2;

    wclear(pWin);

    box(pWin, 0, 0);

    wattron(pWin, CYAN | A_BOLD);
    mvwprintw(pWin, 1, (int)temp, "%s", pTitle);
    wattroff(pWin, CYAN | A_BOLD);
    mvwhline(pWin, 2, 2, ACS_HLINE, WIN_WIDTH_COLS - 4);

    wrefresh(pWin);
}

int execute_cmd_with_progress(const char *script, const char *arg1, const char *arg2, const char *arg3, const char *arg4)
{
    int height = 3;
    int width = PROGRESS_BAR_WIDTH + 5;
    int start_y = WIN_NUM_LINES;
    int start_x = WIN_START_X + 1;

    int status;
    int fd = -1;

    WINDOW *progress_win = newwin(height, width, start_y, start_x);
    wrefresh(progress_win);

    pid_t pid = fork();
    if (pid == 0)
    {
        // Child
        fd = open("/dev/null", O_WRONLY);
        if (fd == -1)
        {
            exit(1);
        }

        dup2(fd, 1);

        execl("/bin/bash", "bash", script, arg1, arg2, arg3, arg4, NULL);

        exit(1); // exit if execl fails
    }
    else if (pid > 0)
    {
        // Parent
        status = wait_with_progress_bar(pid, 5000, 0);
    }
    else
    {
        // Fork failed
        endwin();
        perror("fork");

        exit(1);
    }

    // Note: fd is only set in child process, which doesn't return here
    // Parent process keeps fd = -1, so no file descriptor to close

    delwin(progress_win);

    return (WEXITSTATUS(status));
}

void wait_for_user_input(WINDOW *pWin, int y, int x, char *output)
{
    wattron(pWin, GREEN | A_BOLD);
    mvwprintw(pWin, y, x, "%s", output);
    wattroff(pWin, GREEN | A_BOLD);

    // clear the process bar
    wmove(pWin, 28, 1);
    wclrtoeol(pWin);

    box(pWin, 0, 0);

    wrefresh(pWin);

    int done = 0;

    // wait for keyboard input
    while( done == 0 )
    {
        wgetch(pWin);
        done = 1;
    };
}

void process_item()
{
    draw_deps_selections();
}

// process "ENTER" key events from the Extra packages main menu
void process_pre_menu()
{
    MENU *pMenu = menuPre.pMenu;
    WINDOW *pWin = menuPre.pMenuWindow;
    ITEM *pCurrentItem = current_item(pMenu);

    int index = item_index(pCurrentItem);

    int numDeps = 0;
    char depsMsg[DEFAULT_CHAR_SIZE];

    char args[LARGE_CHAR_SIZE];
    clear_str(args);

    char components[SMALL_CHAR_SIZE];
    clear_str(components);

    DEBUG_UI_MSG(&menuPre, "pre menu: item %d", index);

    bool isSelectable = item_opts(pCurrentItem) == O_SELECTABLE;

    if (isSelectable)
    {
        if (index == PRE_MENU_ITEM_DEPS_ROCM_INDEX)
        {
            g_pPreConfig->rocm_deps = !g_pPreConfig->rocm_deps;
            draw_deps_selections();

            pre_menu_toggle_grey_items( (g_pPreConfig->rocm_deps | g_pPreConfig->driver_deps | g_pPreConfig->graphics_deps) );
        }
        else if (index == PRE_MENU_ITEM_DEPS_DRIVER_INDEX)
        {
            g_pPreConfig->driver_deps = !g_pPreConfig->driver_deps;
            draw_deps_selections();

            pre_menu_toggle_grey_items( (g_pPreConfig->rocm_deps | g_pPreConfig->driver_deps | g_pPreConfig->graphics_deps) );
        }
        else if (index == PRE_MENU_ITEM_DEPS_GRAPHICS_INDEX)
        {
            g_pPreConfig->graphics_deps = !g_pPreConfig->graphics_deps;
            draw_deps_selections();

            pre_menu_toggle_grey_items( (g_pPreConfig->rocm_deps | g_pPreConfig->driver_deps | g_pPreConfig->graphics_deps) );
        }
        else if (index == PRE_MENU_ITEM_DEPS_LIST_INDEX) // list
        {
            char *pTitle = "Dependencies";

            // set the components to list
            if (g_pPreConfig->rocm_deps)
            {
                strncat(components, "rocm ", SMALL_CHAR_SIZE - strlen(components) - 1);
            }
            if (g_pPreConfig->driver_deps)
            {
                strncat(components, "amdgpu ", SMALL_CHAR_SIZE - strlen(components) - 1);
            }
            if (g_pPreConfig->graphics_deps)
            {
                strncat(components, "graphics ", SMALL_CHAR_SIZE - strlen(components) - 1);
            }

            // Build descriptive title based on selections
            if (g_pPreConfig->rocm_deps && !g_pPreConfig->driver_deps && !g_pPreConfig->graphics_deps)
            {
                pTitle = "ROCm Dependencies";
            }
            else if (!g_pPreConfig->rocm_deps && g_pPreConfig->driver_deps && !g_pPreConfig->graphics_deps)
            {
                pTitle = "amdgpu driver Dependencies";
            }
            else if (!g_pPreConfig->rocm_deps && !g_pPreConfig->driver_deps && g_pPreConfig->graphics_deps)
            {
                pTitle = "Graphics Dependencies";
            }
            else if (g_pPreConfig->rocm_deps && g_pPreConfig->driver_deps && !g_pPreConfig->graphics_deps)
            {
                pTitle = "ROCm and amdgpu driver Dependencies";
            }
            else if (g_pPreConfig->rocm_deps && !g_pPreConfig->driver_deps && g_pPreConfig->graphics_deps)
            {
                pTitle = "ROCm and Graphics Dependencies";
            }
            else if (!g_pPreConfig->rocm_deps && g_pPreConfig->driver_deps && g_pPreConfig->graphics_deps)
            {
                pTitle = "amdgpu driver and Graphics Dependencies";
            }
            else if (g_pPreConfig->rocm_deps && g_pPreConfig->driver_deps && g_pPreConfig->graphics_deps)
            {
                pTitle = "ROCm, amdgpu driver, and Graphics Dependencies";
            }

            sprintf(args, "deps=list %s", components);

            // run the dependency list command
            if (execute_cmd("./rocm-installer.sh", args, NULL) == 0)
            {
                display_scroll_window(pTitle, "Required:", DEPS_OUT_FILE, &numDeps);
            }

            sprintf(depsMsg, "%d Dependencies required. %s written.", numDeps, DEPS_OUT_FILE);
            print_menu_msg(&menuPre, WHITE, depsMsg);
        }
        else if (index == PRE_MENU_ITEM_DEPS_VALIDATE_INDEX) // validate
        {
            unpost_menu(pMenu);

            draw_window_title(pWin, "Validate Dependencies");

            char arg1[SMALL_CHAR_SIZE] = {0};
            char arg2[SMALL_CHAR_SIZE] = {0};
            char arg3[SMALL_CHAR_SIZE] = {0};

            char *pArg1 = NULL;
            char *pArg2 = NULL;
            char *pArg3 = NULL;

            // set the components to validate
            if (g_pPreConfig->rocm_deps)
            {
                strncpy(arg1, "rocm", SMALL_CHAR_SIZE - 1);
                pArg1 = arg1;
            }

            if (g_pPreConfig->driver_deps)
            {
                if (pArg1 != NULL)
                {
                    strncpy(arg2, "amdgpu", SMALL_CHAR_SIZE - 1);
                    pArg2 = arg2;
                }
                else
                {
                    strncpy(arg1, "amdgpu", SMALL_CHAR_SIZE - 1);
                    pArg1 = arg1;
                }
            }

            if (g_pPreConfig->graphics_deps)
            {
                if (pArg1 != NULL && pArg2 != NULL)
                {
                    strncpy(arg3, "graphics", SMALL_CHAR_SIZE - 1);
                    pArg3 = arg3;
                }
                else if (pArg1 != NULL)
                {
                    strncpy(arg2, "graphics", SMALL_CHAR_SIZE - 1);
                    pArg2 = arg2;
                }
                else
                {
                    strncpy(arg1, "graphics", SMALL_CHAR_SIZE - 1);
                    pArg1 = arg1;
                }
            }

            // run the dependency validate command
            if (execute_cmd_with_progress("./rocm-installer.sh", "deps=validate", pArg1, pArg2, pArg3) == 0)
            {
                if (display_scroll_window("Validate Dependencies", "Missing:", DEPS_OUT_FILE, &numDeps) != 0)
                {
                    wait_for_user_input(pWin, 3, 1, "All dependencies installed.");
                    print_menu_msg(&menuPre, GREEN, "All dependencies installed.");
                }
                else
                {
                    sprintf(depsMsg, "%d Dependencies missing. %s written.", numDeps, DEPS_OUT_FILE);
                    print_menu_warning_msg(&menuPre, depsMsg);
                }
            }
            else
            {
                print_menu_err_msg(&menuPre, "Failed to validate dependencies.");
            }
        }
        else if (index == PRE_MENU_ITEM_DEPS_INSTALL_INDEX) // Install
        {
            // set the components to install
            clear_str(components);
            if (g_pPreConfig->rocm_deps) strncat(components, "rocm ", SMALL_CHAR_SIZE - strlen(components) - 1);
            if (g_pPreConfig->driver_deps) strncat(components, "amdgpu ", SMALL_CHAR_SIZE - strlen(components) - 1);
            if (g_pPreConfig->graphics_deps) strncat(components, "graphics ", SMALL_CHAR_SIZE - strlen(components) - 1);
            sprintf(args, "deps=install-only %s", components);

            // run the dependency install command
            if (execute_cmd("./rocm-installer.sh", args, pWin) == 0)
            {
                print_menu_msg(&menuPre, GREEN, "All dependencies installed.");
            }
            else
            {
                print_menu_err_msg(&menuPre, "Failed to install dependencies.");
                draw_logs_path(pWin);
            }

            wrefresh(pWin);
        }
        else
        {
            DEBUG_UI_MSG(&menuPre, "Unknown item index");
        }
    }

    pre_menu_draw();
}
