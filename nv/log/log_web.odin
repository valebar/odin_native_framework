#+build js
package nvlog

// core:log's logging procs, formatting with nv/fmt.

import "base:runtime"

import fmt "../fmt"

debug  :: proc(args: ..any, sep := " ", location := #caller_location) { log(.Debug, ..args, sep = sep, location = location) }
info   :: proc(args: ..any, sep := " ", location := #caller_location) { log(.Info, ..args, sep = sep, location = location) }
warn   :: proc(args: ..any, sep := " ", location := #caller_location) { log(.Warning, ..args, sep = sep, location = location) }
error  :: proc(args: ..any, sep := " ", location := #caller_location) { log(.Error, ..args, sep = sep, location = location) }
debugf :: proc(format: string, args: ..any, location := #caller_location) { logf(.Debug, format, ..args, location = location) }
infof  :: proc(format: string, args: ..any, location := #caller_location) { logf(.Info, format, ..args, location = location) }
warnf  :: proc(format: string, args: ..any, location := #caller_location) { logf(.Warning, format, ..args, location = location) }
errorf :: proc(format: string, args: ..any, location := #caller_location) { logf(.Error, format, ..args, location = location) }

@(private)
log :: proc(level: Level, args: ..any, sep := " ", location := #caller_location) {
	logger := context.logger
	if logger.procedure == nil || logger.procedure == nil_logger_proc || level < logger.lowest_level do return
	runtime.DEFAULT_TEMP_ALLOCATOR_TEMP_GUARD()
	logger.procedure(logger.data, level, fmt.tprint(..args, sep = sep), logger.options, location)
}

@(private)
logf :: proc(level: Level, format: string, args: ..any, location := #caller_location) {
	logger := context.logger
	if logger.procedure == nil || logger.procedure == nil_logger_proc || level < logger.lowest_level do return
	runtime.DEFAULT_TEMP_ALLOCATOR_TEMP_GUARD()
	logger.procedure(logger.data, level, fmt.tprintf(format, ..args), logger.options, location)
}
