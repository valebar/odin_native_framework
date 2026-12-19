#+build !js
package nvlog

import clog "core:log"

debug  :: clog.debug
info   :: clog.info
warn   :: clog.warn
error  :: clog.error
debugf :: clog.debugf
infof  :: clog.infof
warnf  :: clog.warnf
errorf :: clog.errorf
