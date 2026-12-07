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
#ifndef _CONFIG_H
#define _CONFIG_H

#include "install_types.h"

// Color pair definitions for ncurses UI
// Single colors (foreground on black background)
#define RED                                 COLOR_PAIR(1)
#define CYAN                                COLOR_PAIR(2)
#define WHITE                               COLOR_PAIR(3)
#define GREEN                               COLOR_PAIR(4)
#define BLUE                                COLOR_PAIR(5)
#define MAGENTA                             COLOR_PAIR(6)
#define YELLOW                              COLOR_PAIR(7)

// White foreground on colored backgrounds
#define WHITE_ON_RED                        COLOR_PAIR(8)
#define WHITE_ON_BLUE                       COLOR_PAIR(9)
#define WHITE_ON_YELLOW                     COLOR_PAIR(10)

// Black foreground on colored backgrounds
#define BLACK_ON_GREEN                      COLOR_PAIR(11)
#define BLACK_ON_WHITE                      COLOR_PAIR(12)
#define BLACK_ON_MAGENTA                    COLOR_PAIR(13)

/* Pre Install Menu Configuration ****************************************************************/

// Structure for all driver menu configuration settings
typedef struct _PRE_MENU_CONFIG
{
    bool rocm_deps;
    bool driver_deps;
    bool graphics_deps;
}PRE_MENU_CONFIG;

/* ROCm Menu Configuration **********************************************************************/

// Structure for all rocm main/sub menu configuration settings
typedef struct _ROCM_MENU_CONFIG
{
    bool install_rocm;
    char rocm_install_path[DEFAULT_CHAR_SIZE];

    bool is_rocm_path_valid;
    bool is_rocm_installed;
    int rocm_pkg_path_index;
    int rocm_runfile_path_index;

    INTSTALL_TYPE rocm_install_type;
    char rocm_paths[MAX_PATHS][LARGE_CHAR_SIZE];
    int  rocm_count;

    char rocm_device[DEFAULT_CHAR_SIZE];      // GFX architecture (e.g., "gfx94x", "gfx110x", "gfx120x")
    char rocm_device_gpu[DEFAULT_CHAR_SIZE];  // GPU name (e.g., "AMD Instinct MI300X", "AMD Radeon RX 7900 XTX")
    char rocm_components[DEFAULT_CHAR_SIZE];  // Component list (e.g., "core,runtime,hip")

    // Pointer to parent config for accessing version info
    struct _OFFLINE_INSTALL_CONFIG *pConfig;
}ROCM_MENU_CONFIG;

/* Driver Menu Configuration ********************************************************************/

// Structure for all driver menu configuration settings
typedef struct _DRIVER_MENU_CONFIG
{
    bool install_driver;
    bool start_driver;

    bool           is_driver_installed;
    INTSTALL_TYPE  driver_install_type;
    char           dkms_status[LARGE_CHAR_SIZE];

    // Pointer to parent config for accessing version info
    struct _OFFLINE_INSTALL_CONFIG *pConfig;
}DRIVER_MENU_CONFIG;

/* Post Install Menu Configuration **************************************************************/

// Structure for all post install menu configuration settings
typedef struct _POST_MENU_CONFIG
{
    bool current_user_grp;
    bool all_user_grp;
    bool rocm_post;
}POST_MENU_CONFIG;

/* Extras Menu Configuration ********************************************************************/

// Structure for all extras menu configuration settings
typedef struct _EXTRAS_MENU_CONFIG
{
    bool            install_graphics;       // user selected the graphics (amdgpu-lib) install
    bool            graphics_available;     // graphics install is allowed (no restriction applies)
    GRAPHICS_BLOCK  graphics_block;         // reason graphics is not available (GRAPHICS_OK if available)
}EXTRAS_MENU_CONFIG;

/* GPU Detection Configuration ******************************************************************/

#define MAX_GPUS 4

// Structure for individual GPU information
typedef struct _GPU_INFO
{
    char device_id[16];      // PCI device ID (e.g., "7448")
    char revision[8];        // Revision ID (e.g., "00")
    char gfx_arch[16];       // GFX architecture (e.g., "gfx110x")
    char name[128];          // Device name (e.g., "AMD GPU" or "AMD Radeon RX 7900 XTX")
} GPU_INFO;

// Structure for GPU detection results
typedef struct _GPU_DETECTION
{
    int num_gpus;            // Number of GPUs detected
    GPU_INFO gpus[MAX_GPUS]; // Array of detected GPUs
    int status;              // 0=success, 1=no GPU, 2=unknown, 3=mixed archs
    bool detected;           // true if detection was attempted
    bool is_ryzen_apu;       // true if ANY detected GPU is a Ryzen APU (component-rocm/deps/ryzen-apu-archs.txt)
} GPU_DETECTION;

/* Global Configuration ************************************************************************/

// Global Installer create configuration
typedef struct _OFFLINE_INSTALL_CONFIG
{
    // Version info read from VERSION file at runtime
    char installerVersion[64];      // Line 1: INSTALLER_VERSION (e.g., "2.0.0")
    char rocmVersion[64];            // Line 2: ROCM_VER (e.g., "7.11.0")
    char buildPullInfo[64];          // Line 3: BUILD_PULL_INFO (e.g., "nightly-22188089855", "1")
    char buildRunId[64];             // Line 4: BUILD_RUNID (e.g., "1")
    char buildWorkflowNum[64];       // Line 5: BUILD_WORKFLOW_NUM (e.g., "1")
    char amdgpuDkmsBuild[64];        // Line 6: AMDGPU_DKMS_BUILD_NUM (e.g., "6.18.4-2286447")

    // Runtime distro detection
    char distroName[64];
    char distroID[64];
    char distroVersion[64];

    DISTRO_TYPE distroType;
    char kernelVersion[128];

    PRE_MENU_CONFIG     pre_config;
    ROCM_MENU_CONFIG    rocm_config;
    DRIVER_MENU_CONFIG  driver_config;
    POST_MENU_CONFIG    post_config;
    EXTRAS_MENU_CONFIG  extras_config;

    // GPU detection results
    GPU_DETECTION       gpu_detection;

    // global configuration
    bool                install;
}OFFLINE_INSTALL_CONFIG;


#endif // _CONFIG_H
