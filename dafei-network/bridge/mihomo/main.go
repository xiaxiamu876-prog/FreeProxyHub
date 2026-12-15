package main

/*
#include <stdlib.h>
*/
import "C"

import (
	"context"
	"fmt"
	"os"
	"sync"
	"time"
	"unsafe"

	Cfg "github.com/metacubex/mihomo/config"
	"github.com/metacubex/mihomo/constant"
	"github.com/metacubex/mihomo/hub/executor"
	"github.com/metacubex/mihomo/log"
	"github.com/metacubex/mihomo/tunnel"
	"github.com/metacubex/mihomo/common/utils"
)

var (
	mu      sync.Mutex
	running bool
	lastErr string
	curCfg  *Cfg.Config
)

//export DfyVersion
func DfyVersion() *C.char { return C.CString("mihomo v1.19.13 (dafeiyu bridge)") }

//export DfyLastError
func DfyLastError() *C.char { return C.CString(lastErr) }

//export DfyFree
func DfyFree(p *C.char) { C.free(unsafe.Pointer(p)) }

// DfyStart loads Clash YAML config at configPath, attaches Android TUN fd.
// homeDir is app-private dir for geodata/rule cache. Returns 0 ok, -1 error.
//
//export DfyStart
func DfyStart(configPath *C.char, tunFd C.int, homeDir *C.char) C.int {
	mu.Lock()
	defer mu.Unlock()
	home := C.GoString(homeDir)
	if home != "" {
		_ = os.MkdirAll(home, 0o755)
		constant.SetHomeDir(home)
	}
	cfg, err := executor.ParseWithPath(C.GoString(configPath))
	if err != nil {
		lastErr = err.Error()
		return -1
	}
	cfg.General.Tun.Enable = true
	cfg.General.Tun.FileDescriptor = int(tunFd)
	cfg.General.Tun.AutoRoute = false
	cfg.General.Tun.AutoDetectInterface = false
	cfg.General.Tun.Stack = constant.TunGvisor
	if len(cfg.General.Tun.DNSHijack) == 0 {
		cfg.General.Tun.DNSHijack = []string{"any:53"}
	}
	executor.ApplyConfig(cfg, true)
	curCfg = cfg
	running = true
	log.Infoln("[dafeiyu] mihomo started tunFd=%d", int(tunFd))
	return 0
}

//export DfyStop
func DfyStop() C.int {
	mu.Lock()
	defer mu.Unlock()
	if !running || curCfg == nil {
		return 0
	}
	curCfg.General.Tun.Enable = false
	executor.ApplyConfig(curCfg, true)
	running = false
	return 0
}

// DfyDelay URL-tests a proxy/group by name, returns ms or -1.
//
//export DfyDelay
func DfyDelay(name *C.char, url *C.char) C.int {
	p, ok := tunnel.Proxies()[C.GoString(name)]
	if !ok {
		lastErr = fmt.Sprintf("proxy %s not found", C.GoString(name))
		return -1
	}
	ctx, cancel := context.WithTimeout(context.Background(), 8*time.Second)
	defer cancel()
	ms, err := p.URLTest(ctx, C.GoString(url), utils.IntRanges[uint16]{})
	if err != nil {
		lastErr = err.Error()
		return -1
	}
	return C.int(ms)
}

func main() {}
