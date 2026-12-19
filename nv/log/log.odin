package nvlog

// core:log for nv and its apps: core:log itself natively (log_native.odin); on the web, its
// logging procs over nv/fmt's small printing (log_web.odin), since core:log formats with core:fmt.

import "base:runtime"

Logger  :: runtime.Logger
Level   :: runtime.Logger_Level
Options :: runtime.Logger_Options

nil_logger_proc :: runtime.default_logger_proc
nil_logger      :: runtime.default_logger
