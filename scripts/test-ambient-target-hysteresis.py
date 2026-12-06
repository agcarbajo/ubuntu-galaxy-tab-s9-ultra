#!/usr/bin/env python3
"""Compile the patched GNOME 50 ambient controller and exercise it.

The controller (packaging/gnome-settings-daemon/ambient-target-hysteresis.patch)
follows Android's AutomaticBrightnessController: log-lux fast and slow
averages, a hysteresis band, brighten/darken debounce, anchoring the current
light to the Shell's neutral 0.5 and ramped targets.  This extracts its
functions from the patched gsd-power-manager.c and runs them on a simulated
clock: no target change for steady or noisy light, the light of the screen
itself or 1-lux steps in the dark; one smooth monotonic ramp for a real change.
"""
import pathlib
import re
import subprocess
import sys
import tempfile

source = pathlib.Path(sys.argv[1]).read_text()
defines = "\n".join(line for line in source.splitlines() if line.startswith("#define GSD_AMBIENT_"))
start = source.index("static double\nambient_target_for_lux (")
end = source.index("\nstatic gboolean\nambient_tick_cb (gpointer user_data)\n{", start)
assert re.search(r"GSD_AMBIENT_BRIGHTEN_DEBOUNCE_US", defines), "controller defines missing"

fixture = r'''
#include <glib.h>
#include <math.h>
#include <assert.h>
#include <stdio.h>
typedef struct {
 gboolean ambient_norm_required, ambient_have_sample;
 double ambient_lux_last, ambient_fast, ambient_slow, ambient_stable_lux, ambient_ref_lux;
 double ambient_target_goal, ambient_target_sent;
 gint64 ambient_tick_last_time, ambient_brighten_since, ambient_darken_since;
 guint ambient_tick_id, ambient_tick_interval;
} GsdPowerManager;
static double sent = -1; static int sends = 0, reversals = 0; static double last_dir = 0;
static void shell_brightness_set_auto_target (GsdPowerManager *m, double v) {
 double dir = v - sent;
 if (sent >= 0 && last_dir != 0 && dir * last_dir < 0) reversals++;
 if (sent >= 0 && dir != 0) last_dir = dir;
 sent = v; sends++;
}
#undef g_debug
#define g_debug(...) do {} while (0)
'''

main = r'''
static gboolean ambient_tick_cb (gpointer d) { return G_SOURCE_REMOVE; }
static gint64 now = 1000000;
static GsdPowerManager m;
static void run (double seconds, double lux, double noise, unsigned *seed) {
 for (double t = 0; t < seconds; t += 0.25) {
  double n = noise ? ((double) (rand_r (seed) % 2001) / 1000.0 - 1.0) * noise : 0;
  m.ambient_lux_last = lux * (1.0 + n); now += 250000; ambient_update (&m, now);
 }
}
static void reset_counts (void) { sends = 0; reversals = 0; last_dir = 0; }
int main (void) {
 unsigned seed = 7;
 m.ambient_target_sent = -1; m.ambient_norm_required = TRUE;
 /* Login: whatever is on screen is anchored at 0.5 (output == slider). */
 m.ambient_lux_last = 85; ambient_update (&m, now);
 assert (fabs (sent - 0.5) < 1e-9);
 /* Steady room with +-8 % content/self-light noise: nothing moves. */
 reset_counts (); run (60, 85, 0.08, &seed); assert (sends == 0);
 /* A one-second flash is not a change of light. */
 run (1, 300, 0, &seed); run (10, 85, 0.03, &seed); assert (sends == 0);
 /* Brighter room: one monotonic ramp, settled in a few seconds. */
 reset_counts (); run (8, 170, 0.03, &seed);
 double goal = 0.5 + 0.30 * log10 (170.0 / 85.0);
 assert (sends > 1); assert (reversals == 0); assert (fabs (sent - goal) < 0.02);
 /* Darker room: waits longer, then ramps down without reversing. */
 reset_counts (); run (3, 40, 0.03, &seed); assert (sends == 0);
 run (12, 40, 0.03, &seed); assert (sends > 1); assert (reversals == 0); assert (sent < goal);
 /* Low light, 1-lux steps (20-30 % each): nothing moves. */
 run (20, 3, 0, &seed); reset_counts ();
 for (int i = 0; i < 120; i++) run (0.5, 2 + (rand_r (&seed) % 4), 0, &seed);
 assert (sends == 0);
 /* A slider move re-anchors at 0.5 at once. */
 reset_counts (); m.ambient_norm_required = TRUE; run (0.25, 3, 0, &seed);
 assert (fabs (sent - 0.5) < 1e-9);
 ambient_stop (&m);
 g_print ("PASS: login anchor, steady noise, flash, brighten/darken ramps, low light, re-anchor\n");
 return 0;
}
'''

with tempfile.TemporaryDirectory() as tmp:
    path = pathlib.Path(tmp)
    (path / "test.c").write_text(fixture + defines + "\n" + source[start:end] + main)
    flags = subprocess.check_output(["pkg-config", "--cflags", "--libs", "glib-2.0"], text=True).split()
    subprocess.run(["cc", "-Wall", "-Werror", "-Wno-unused-function", str(path / "test.c"),
                    "-o", str(path / "test"), *flags, "-lm"], check=True)
    subprocess.run([str(path / "test")], check=True)
