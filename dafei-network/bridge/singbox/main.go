package main

/*
#include <stdlib.h>
*/
import "C"

import (
	"context"
	"net"
	"net/netip"
	"os"
	"sync"
	"syscall"
	"unsafe"

	"github.com/sagernet/sing-box"
	"github.com/sagernet/sing-box/adapter"
	"github.com/sagernet/sing-box/common/process"
	"github.com/sagernet/sing-box/common/urltest"
	"github.com/sagernet/sing-box/experimental/libbox/platform"
	"github.com/sagernet/sing-box/include"
	"github.com/sagernet/sing-box/option"
	"github.com/sagernet/sing-tun"
	"github.com/sagernet/sing/common/json"
	"github.com/sagernet/sing/common/logger"
	"github.com/sagernet/sing/service"
	"github.com/sagernet/sing/service/filemanager"
	"github.com/sagernet/sing/common/control"
	"github.com/sagernet/sing/common/x/list"
)

var (
	mu      sync.Mutex
	inst    *box.Box
	cancel  context.CancelFunc
	lastErr string
	tunFd   int
)

//export DfyVersion
func DfyVersion() *C.char { return C.CString("sing-box v1.11.15 (dafeiyu bridge)") }

//export DfyLastError
func DfyLastError() *C.char { return C.CString(lastErr) }

//export DfyFree
func DfyFree(p *C.char) { C.free(unsafe.Pointer(p)) }

type platformImpl struct{}

func (p *platformImpl) Initialize(adapter.NetworkManager) error { return nil }
func (p *platformImpl) UsePlatformAutoDetectInterfaceControl() bool { return false }
func (p *platformImpl) AutoDetectInterfaceControl(fd int) error { return nil }
func (p *platformImpl) OpenTun(options *tun.Options, _ option.TunPlatformOptions) (tun.Tun, error) {
	dupFd, err := syscall.Dup(tunFd)
	if err != nil { return nil, err }
	options.FileDescriptor = dupFd
	options.AutoRoute = false
	return tun.New(*options)
}
type monitor struct{}
func (m *monitor) Start() error { return nil }
func (m *monitor) Close() error { return nil }
func (m *monitor) DefaultInterface() *control.Interface { return nil }
func (m *monitor) OverrideAndroidVPN() bool { return true }
func (m *monitor) AndroidVPNEnabled() bool { return true }
func (m *monitor) RegisterCallback(tun.DefaultInterfaceUpdateCallback) *list.Element[tun.DefaultInterfaceUpdateCallback] { return nil }
func (m *monitor) UnregisterCallback(*list.Element[tun.DefaultInterfaceUpdateCallback]) {}
func (p *platformImpl) CreateDefaultInterfaceMonitor(logger.Logger) tun.DefaultInterfaceMonitor { return &monitor{} }
func (p *platformImpl) Interfaces() ([]adapter.NetworkInterface, error) {
	ifs, err := net.Interfaces()
	if err != nil { return nil, err }
	var out []adapter.NetworkInterface
	for _, i := range ifs {
		ni := adapter.NetworkInterface{Interface: control.Interface{Index: i.Index, MTU: i.MTU, Name: i.Name, Flags: i.Flags}}
		addrs, _ := i.Addrs()
		for _, a := range addrs {
			if ipnet, ok := a.(*net.IPNet); ok {
				if addr, ok := netip.AddrFromSlice(ipnet.IP); ok {
					ones, _ := ipnet.Mask.Size()
					ni.Addresses = append(ni.Addresses, netip.PrefixFrom(addr, ones))
				}
			}
		}
		out = append(out, ni)
	}
	return out, nil
}
func (p *platformImpl) UnderNetworkExtension() bool { return false }
func (p *platformImpl) IncludeAllNetworks() bool { return false }
func (p *platformImpl) ClearDNSCache() {}
func (p *platformImpl) ReadWIFIState() adapter.WIFIState { return adapter.WIFIState{} }
func (p *platformImpl) FindProcessInfo(ctx context.Context, network string, source, destination netip.AddrPort) (*process.Info, error) {
	return nil, process.ErrNotFound
}
func (p *platformImpl) SendNotification(*platform.Notification) error { return nil }

//export DfyStart
func DfyStart(configPath *C.char, fd C.int, homeDir *C.char) C.int {
	mu.Lock(); defer mu.Unlock()
	tunFd = int(fd)
	home := C.GoString(homeDir)
	_ = os.MkdirAll(home, 0o755)
	content, err := os.ReadFile(C.GoString(configPath))
	if err != nil { lastErr = err.Error(); return -1 }
	ctx := box.Context(context.Background(), include.InboundRegistry(), include.OutboundRegistry(), include.EndpointRegistry())
	ctx = filemanager.WithDefault(ctx, home, home, os.Getuid(), os.Getgid())
	var options option.Options
	if err := json.UnmarshalContext(ctx, content, &options); err != nil { lastErr = err.Error(); return -1 }
	// Android 路由由 VpnService 管理
	for i := range options.Inbounds {
		if options.Inbounds[i].Type == "tun" {
			if tunOpts, ok := options.Inbounds[i].Options.(*option.TunInboundOptions); ok {
				tunOpts.AutoRoute = false; tunOpts.StrictRoute = false
			}
		}
	}
	ctx, cancelFn := context.WithCancel(ctx)
	cancel = cancelFn
	ctx = service.ContextWithPtr(ctx, urltest.NewHistoryStorage())
	service.MustRegister[platform.Interface](ctx, &platformImpl{})
	instance, err := box.New(box.Options{Context: ctx, Options: options})
	if err != nil { lastErr = err.Error(); cancelFn(); return -1 }
	if err := instance.Start(); err != nil { lastErr = err.Error(); cancelFn(); return -1 }
	inst = instance
	return 0
}

//export DfyStop
func DfyStop() C.int {
	mu.Lock(); defer mu.Unlock()
	if inst != nil { _ = inst.Close(); inst = nil }
	if cancel != nil { cancel() }
	return 0
}

//export DfyDelay
func DfyDelay(name *C.char, url *C.char) C.int {
	// sing-box 延迟经 urltest 组内部测速；此处返回 -1 表示走服务测速(HTTP)路径
	lastErr = "sing-box delay via service speed test"
	return -1
}

func main() {}
