// Shared window creation knobs: RefreshMode and WindowOptions live here so
// every backend — native and custom — accepts run_window_with_options. Only
// the custom renderer acts on the renderer-specific fields (sample_count,
// refresh, gl_load, background); native backends honor title, size and
// minimum size and ignore the rest.
module ui2

// RefreshMode selects how a window decides to redraw.
//
// continuous rebuilds and repaints on every vsync, which is what the
// immediate backend has always done: anything can change between frames, so
// nothing has to remember to ask for a repaint.
//
// on_demand rebuilds only when something asks: window and input events, `after`
// timers, running animations, and application calls to request_refresh from
// its own threads. Between those the frame callback draws nothing, Sokol still
// throttles itself to the display, and the window idles at a fraction of the
// continuous cost. An application whose frames come from outside the window —
// a video surface fed by a player, for example — calls request_refresh from
// the player thread whenever new content is ready.
//
// manual suppresses the frame callback between explicit asks, like on_demand
// did before the frame scheduler took over: refresh and request_refresh wake
// the loop for exactly one coalesced frame, deadlines and running animations
// wake their own continuation, and nothing else draws — no per-vsync present,
// no keep-alive redraw.
pub enum RefreshMode {
	continuous
	on_demand
	manual
}

// WindowOptions carries the window creation knobs run_window_with_options
// accepts on top of what run_window takes positionally. gl_load scopes which
// EGL vendor libraries glvnd may load before the window's GL context
// initializes (Linux only; see GlLoad), and UI2_GL_VENDOR overrides it
// without a recompile.
pub struct WindowOptions {
pub:
	title      string
	width      int
	height     int
	min_width  int
	min_height int
	// sample_count is Sokol's antialiasing level for the window's framebuffer.
	// Flat immediate-mode geometry gains nothing visible from 4x, and weak GPUs
	// pay the fill rate for it; 1 turns antialiasing off.
	sample_count int         = 4
	refresh      RefreshMode = .on_demand
	gl_load      GlLoad      = .auto
	// background keeps the window's frames running while the window is
	// hidden — iconified, minimized, or parked on another workspace — instead
	// of suspending the frame coordinator. Nothing is presented while hidden;
	// the frames exist so the application keeps its own machinery fed: a
	// custom renderer whose surface is drained inside the frame (a video
	// player's mpv render call, say) must keep consuming frames, or the
	// source stalls and playback stops the moment the window is hidden.
	// Windows that only show UI pay nothing for this — leave it off and a
	// hidden window suspends, as before.
	background bool
}
