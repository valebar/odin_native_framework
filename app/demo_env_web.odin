#+build js
package main

// The web has no environment: NV_DEMO is native only.
demo_from_env :: proc(s: ^State) {}
