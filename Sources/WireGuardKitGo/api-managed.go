/* SPDX-License-Identifier: MIT */

package main

// The managed client: wg-portal's pkg/wgpclient/apple chooses node and transport. Only the extension can configure the VPN
// interface, so a Swift thread (ManagedTunnel) waits in wgManagedNext and answers with wgManagedGive. One tunnel at a time.
// Strings returned to Swift are freed there.

import "C"

import (
	"bytes"
	"encoding/json"
	"errors"
	"log/slog"
	"sync/atomic"

	"github.com/h44z/wg-portal/pkg/clientapi"
	"github.com/h44z/wg-portal/pkg/wgpclient/apple"
)

var managed atomic.Pointer[apple.Session]

type logWriter struct{}

func (logWriter) Write(p []byte) (int, error) {
	CLogger(0).Printf("%s", bytes.TrimRight(p, "\n"))
	return len(p), nil
}

func init() {
	slog.SetDefault(slog.New(slog.NewTextHandler(logWriter{}, &slog.HandlerOptions{
		ReplaceAttr: func(groups []string, a slog.Attr) slog.Attr {
			if len(groups) == 0 && a.Key == slog.TimeKey { // the app's log has its own
				return slog.Attr{}
			}
			return a
		}})))
}

// wgManagedStart returns an error message, or NULL.
//
//export wgManagedStart
func wgManagedStart(config, statePath, version *C.char) *C.char {
	wgManagedStop() // the system may start a tunnel again in the same process
	s, err := apple.Start(C.GoString(config), C.GoString(statePath), C.GoString(version))
	if err != nil {
		return C.CString(err.Error())
	}
	managed.Store(s)
	return nil
}

//export wgManagedStop
func wgManagedStop() {
	if s := managed.Swap(nil); s != nil {
		s.Stop()
	}
}

// wgManagedNext waits for network settings to apply and returns them as JSON (apple.Settings); NULL = the tunnel stopped.
//
//export wgManagedNext
func wgManagedNext() *C.char {
	s := managed.Load()
	if s == nil {
		return nil
	}
	settings, ok := s.Next()
	if !ok {
		return nil
	}
	raw, err := json.Marshal(settings)
	if err != nil {
		slog.Error("cannot pass on the network settings", "error", err)
		return nil
	}
	return C.CString(string(raw))
}

// wgManagedGive answers wgManagedNext: the interface's file descriptor, or -1 when the settings could not be applied.
//
//export wgManagedGive
func wgManagedGive(tunFd int32) {
	if s := managed.Load(); s != nil {
		s.Give(int(tunFd))
	}
}

//export wgManagedNetworkChanged
func wgManagedNetworkChanged(online int32) {
	if s := managed.Load(); s != nil {
		s.NetworkChanged(online != 0)
	}
}

// wgManagedStatus is wgpclient.Live as JSON; NULL before the first round.
//
//export wgManagedStatus
func wgManagedStatus() *C.char {
	s := managed.Load()
	if s == nil || s.Live() == nil {
		return nil
	}
	raw, err := json.Marshal(s.Live())
	if err != nil {
		return nil
	}
	return C.CString(string(raw))
}

var errStopped = errors.New("the tunnel is not running")

// wgManagedChoose is apple.Session.Choose. It returns an error message, or NULL.
//
//export wgManagedChoose
func wgManagedChoose(what, choice *C.char) *C.char {
	err := errStopped
	if s := managed.Load(); s != nil {
		err = s.Choose(C.GoString(what), C.GoString(choice))
	}
	return message(err)
}

// wgManagedReportSpeed is apple.Session.ReportSpeed for clientapi.SpeedStats as JSON. It returns an error message, or NULL.
//
//export wgManagedReportSpeed
func wgManagedReportSpeed(result *C.char) *C.char {
	var speed clientapi.SpeedStats
	err := json.Unmarshal([]byte(C.GoString(result)), &speed)
	if s := managed.Load(); s == nil {
		err = errStopped
	} else if err == nil {
		err = s.ReportSpeed(speed)
	}
	return message(err)
}

func message(err error) *C.char {
	if err == nil {
		return nil
	}
	return C.CString(err.Error())
}

// wgManagedGetConfig is wgGetConfig for the managed tunnel; NULL before there is an interface.
//
//export wgManagedGetConfig
func wgManagedGetConfig() *C.char {
	if s := managed.Load(); s != nil {
		if conf := s.Uapi(); conf != "" {
			return C.CString(conf)
		}
	}
	return nil
}
