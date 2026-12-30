/* SPDX-License-Identifier: MIT
 *
 * Copyright (C) 2018-2023 WireGuard LLC. All Rights Reserved.
 */

#ifndef WIREGUARD_H
#define WIREGUARD_H

#include <sys/types.h>
#include <stdint.h>
#include <stdbool.h>

typedef void(*logger_fn_t)(void *context, int level, const char *msg);
extern void wgSetLogger(void *context, logger_fn_t logger_fn);
extern int wgTurnOn(const char *settings, int32_t tun_fd);
extern void wgTurnOff(int handle);
extern int64_t wgSetConfig(int handle, const char *settings);
extern char *wgGetConfig(int handle);
extern void wgBumpSockets(int handle);
extern void wgDisableSomeRoamingForBrokenMobileSemantics(int handle);
extern const char *wgVersion();

extern char *wgManagedStart(const char *config, const char *state_path, const char *version);
extern void wgManagedStop(void);
extern char *wgManagedNext(void);
extern void wgManagedGive(int32_t tun_fd);
extern void wgManagedNetworkChanged(int32_t online);
extern char *wgManagedGetConfig(void);
extern char *wgManagedStatus(void);
extern char *wgManagedChoose(const char *what, const char *choice);
extern char *wgManagedReportSpeed(const char *result);

#endif
