#+build windows
#+private
package nv

// A file handed to the running app: another process (the one Explorer started for a double-click)
// finds the app's window and sends the path as WM_COPYDATA, which the window passes to the open
// handler (set_open_files_handler) after bringing itself forward.

import "base:runtime"
import "core:strings"
import win "core:sys/windows"

foreign import kernel32 "system:Kernel32.lib"
foreign import user32 "system:User32.lib"

@(default_calling_convention = "system", private)
foreign kernel32 {
	QueryFullProcessImageNameW :: proc(hProcess: win.HANDLE, dwFlags: win.DWORD, lpExeName: win.LPWSTR, lpdwSize: win.PDWORD) -> win.BOOL ---
}

@(default_calling_convention = "system", private)
foreign user32 {
	AllowSetForegroundWindow :: proc(dwProcessId: win.DWORD) -> win.BOOL ---
}

// WM_COPYDATA's dwData for a path ("NVOF").
@(private) OPEN_FILE_COPYDATA :: 0x4E564F46

// Hands `path` to a running instance of this executable (a visible nv window of another process
// started from the same file), trying for about 3 s while it starts: true once it took the path.
// Returns at once when no other process runs this executable.
_send_open_file :: proc(path: string) -> bool {
	me, ok := open_files_exe_path(win.GetCurrentProcessId(), context.temp_allocator)
	if !ok || path == "" do return false
	find := Open_Files_Find{exe = me, self = win.GetCurrentProcessId(), ctx = context}
	for _ in 0 ..< 30 {
		find.found, find.pid = nil, 0
		win.EnumWindows(open_files_enum, win.LPARAM(uintptr(&find)))
		if find.found != nil || !open_files_peer_running(me, find.self) do break
		win.Sleep(100)
	}
	if find.found == nil do return false
	AllowSetForegroundWindow(find.pid)
	data := win.COPYDATASTRUCT{dwData = OPEN_FILE_COPYDATA, cbData = win.DWORD(len(path)), lpData = raw_data(path)}
	handled: win.DWORD_PTR
	sent := win.SendMessageTimeoutW(find.found, win.WM_COPYDATA, 0, win.LPARAM(uintptr(&data)), win.SMTO_ABORTIFHUNG, 5000, &handled)
	return sent != 0 && handled != 0
}

@(private) Open_Files_Find :: struct {
	exe:   string,
	self:  win.DWORD,
	found: win.HWND,
	pid:   win.DWORD,
	ctx:   runtime.Context,
}

@(private)
open_files_enum :: proc "system" (hwnd: win.HWND, lparam: win.LPARAM) -> win.BOOL {
	f := (^Open_Files_Find)(uintptr(lparam))
	context = f.ctx
	if !win.IsWindowVisible(hwnd) do return true
	name: [64]u16
	n := win.GetClassNameW(hwnd, &name[0], len(name))
	class, _ := win.utf16_to_utf8(name[:n], context.temp_allocator)
	if class != CLASS_WINDOW do return true
	pid: win.DWORD
	win.GetWindowThreadProcessId(hwnd, &pid)
	if pid == f.self do return true
	exe, ok := open_files_exe_path(pid, context.temp_allocator)
	if !ok || !strings.equal_fold(exe, f.exe) do return true
	f.found, f.pid = hwnd, pid
	return false
}

// Another process started from `exe`.
@(private)
open_files_peer_running :: proc(exe: string, self: win.DWORD) -> bool {
	snap := win.CreateToolhelp32Snapshot(win.TH32CS_SNAPPROCESS, 0)
	if snap == win.INVALID_HANDLE_VALUE do return false
	defer win.CloseHandle(snap)
	e := win.PROCESSENTRY32W{dwSize = size_of(win.PROCESSENTRY32W)}
	for ok := win.Process32FirstW(snap, &e); ok; ok = win.Process32NextW(snap, &e) {
		if e.th32ProcessID == self do continue
		path, found := open_files_exe_path(e.th32ProcessID, context.temp_allocator)
		if found && strings.equal_fold(path, exe) do return true
	}
	return false
}

@(private)
open_files_exe_path :: proc(pid: win.DWORD, allocator := context.allocator) -> (string, bool) {
	process := win.OpenProcess(win.PROCESS_QUERY_LIMITED_INFORMATION, false, pid)
	if process == nil do return "", false
	defer win.CloseHandle(process)
	buf: [1024]u16
	size := win.DWORD(len(buf))
	if !QueryFullProcessImageNameW(process, 0, &buf[0], &size) do return "", false
	s, err := win.utf16_to_utf8(buf[:size], allocator)
	return s, err == nil
}

// The window's WM_COPYDATA: true when it was a path for the open handler.
@(private)
open_files_copydata :: proc(hwnd: win.HWND, data: ^win.COPYDATASTRUCT) -> bool {
	if data == nil || data.dwData != OPEN_FILE_COPYDATA || data.lpData == nil do return false
	path := string(([^]u8)(data.lpData)[:data.cbData])
	top := g_windows.parking if g_windows.parking != nil else hwnd
	if win.IsIconic(top) do win.ShowWindow(top, win.SW_RESTORE)
	win.SetForegroundWindow(top)
	open_files_notify(path)
	return true
}
