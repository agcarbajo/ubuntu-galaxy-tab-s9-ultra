# SM-X910 hardware status

**2026-10-19 storage-resume recurrence:** the owner observed UFS read errors
and a read-only root after cover sleep on Linux 7.2.9. Authorized TWRP journal
recovery and free-block summary correction completed; a forced read-only fsck
then returned zero. The owner confirmed boot and desktop unlock; verified SSH,
GDM, read/write root and a file write/fsync/readback also passed. Deep suspend
remains provisional; the precise
resume failure and its kernel fix are still under investigation. See
[recovery evidence](resume-recovery.md).

**2.0.0 release validation, 2026-10-19:** Ubuntu 26.04 / GNOME 50 / Linux
7.2.9 is the current release baseline. The accepted physical checks are recorded
below and in the [Resolute follow-up](resolute-followup-20261018.md). The older
Ubuntu 24.04 matrix remains historical evidence; it is not a claim that every
peripheral and recovery path was retested on 26.04.

**Experimental 26.04 branch, 2026-10-18:** the migration's initramfs dispatcher
failure was repaired and Ubuntu 26.04.1 / GNOME 50.1 / Linux 7.2.9 completed
multiple boots on the tablet. Device 2.91 also repairs lost local fingerprint
NVM and GNOME 50 overlay compatibility; the owner confirmed lock-screen unlock
and Galaxy Companion verification. This does not transfer the entire Noble
hardware matrix to Resolute. See the
[recovery record](recovery-26.04-bootloop-20261018.md) for evidence and limits.

**Resolute follow-up, 2026-10-18:** the owner confirmed S Pen battery reporting,
Switch Pro inputs in Eden, and OSK vibration in both an application and the lock
screen, plus correct time before Wi-Fi after a full power-off. The owner
also confirmed sound through both internal speakers and an
HDMI capture device after refreshing stale desktop-portal realtime limits.
Browser playback pauses when changing output and must be resumed. USB-C resume
still needs checks. HDMI unplug/replug and return to speakers work with the
packaged hotplug helper. A combined UCM
profile temporarily regressed internal audio to Dummy Output; independent HDMI
and HiFi profiles restored the speakers/microphone and survived reboot. See the
[follow-up record](resolute-followup-20261018.md); the old ZIP is not regenerated.

**2026-10-19 acceptance:** the signed Android Dualboot app opens on One UI 8 /
Android 16 and successfully returns to the selected Ubuntu 26.04 installation.
OSK haptics also work at initial GDM login and administrator authentication.
The previous-system removal row displays about 89 GiB without deleting it.
Short cover typing did not reproduce repeats; intermittent behavior remains
provisional. GNOME 50 automatic-brightness hysteresis reduced 79 backlight
changes / 36 reversals to one change / zero reversals in the same 90-second
stable-light test. The owner confirmed adaptation to changed illumination and
subsequent stabilization. Original manual/automatic settings were restored.

Last updated: 2026-09-28, after the Ubuntu boot-set synchronization;
fingerprint optical acceptance and speaker listening validation remain pending.

The local port version is set to 1.3.0 for the next build and in the owner's
tablet release identity. This is local metadata; no 1.3.0 release image has
been built or published by this change.

Device 2.78 / overlay 23, libfprint gts9u52 and the matched
fprintd/libpam-fprintd gts9u2 pair are installed. The owner reports faster
fingerprint detection, immediate password unlock on Intro, and successful
unlock with both saved fingers. The live `common-auth` profile runs
`pam_fprintd` within `gdm-password`; the service-specific PAM fix bypasses
that scan in the password worker while preserving the separate biometric path.

Device 2.61 / fingerprint overlay 19 and libfprint gts9u50 were physically
tested; a second 240 fps video still showed the exit dip and rebound. Device
2.62 / overlay 20 and libfprint gts9u51 were loaded and physically tested.
Shell received the release hint after 1 ms, but a third 240 fps video still
shows the entry dip and exit rebound. The visual regression remains open.
Device 2.63 / overlay 21 used the native presentation gate in a real attempt
(20 ms, no fallback), but the owner saw no further visual improvement. Device
2.64 / overlay 22 is now installed and loaded; it keeps compensation until
panel HBM has turned off, then fades it. The owner tried it and reports that
the darkening still looks the same. The visual regression remains open, and
the owner chose to stop further work on it.

Ubuntu **boots** on the tablet. This matrix explicitly separates what is
inherited from what has been checked, and no component reaches ✅ without a real
observation.

## Baseline

- Device: Samsung Galaxy Tab S9 Ultra Wi-Fi, SM-X910, `gts9uwifi`.
- SoC: Qualcomm Snapdragon 8 Gen 2, SM8550/kalama; Adreno 740 GPU.
- Kernel: Linux mainline 7.2-rc3, pinned at commit
  `a13c140cc289c0b7b3770bce5b3ad42ab35074aa`.
- Origin of the hardware support: postmarketOS v1.71 (kernel r114, device r44,
  firmware r10).
- Target userspace: Ubuntu 24.04 LTS arm64, systemd, GNOME on Wayland.
- Root filesystem: ext4 on the internal UFS since v0.18 — in `linuxroot` when
  the disk has been split, in `userdata` when it has not. Samsung's ABL loads
  `boot` and `init_boot`, and the DTB/cmdline from `vendor_boot`, off that same
  UFS. Up to v0.17 the root lived on an ext4 microSD.

For the first milestone **the same 7.2-rc3 kernel and the same DTS already
proven** are used. Updating the kernel is postponed until parity is reached:
mixing a distribution change with a kernel jump would make any regression
impossible to attribute.

## Evidence levels

Every row in the matrix carries one of these. "The driver probes" is not
accepted as proof that something works.

| Level | Meaning |
|---|---|
| **measured** | Confirmed in logs or instrumentation of the Ubuntu system itself |
| **observed** | Seen physically by the assistant (an OBS capture) or by the owner |
| **confirmed** | The owner declares it working after a specific test |
| **inherited** | Validated on postmarketOS v1.71, not yet on Ubuntu |
| **assumed** | Neither tested nor validated on any distribution |

## Matrix

| Component | pmOS v1.71 | Ubuntu | Level | Notes |
|---|---|---|---|---|
| Android v4 boot + microSD root | ✅ | ✅ | confirmed | Boots from microSD with `root=LABEL=UBTS9U_ROOT`. Its own legacy-LZ4 initramfs inside `init_boot`. This is the chain up to v0.17 |
| Boot with the root on the UFS | — | ✅ | confirmed | v0.18 writes the root into `userdata` and boots with `root=LABEL=UBTS9U_UFS`. Flashed by sideload and booted on the device on 2026-08-10. Only where the initramfs looks for the root changes; the rest of the chain is the same |
| Dual boot beside Android | — | ✅ | confirmed | Since v1.0.0. `gts9u-split.zip` creates `linuxroot`, the installer goes there, and both systems' boot sets are saved while the ZIP runs. Tested in both directions against One UI and LineageOS |
| Internal display 2960×1848@120 | ✅ | ✅ | measured | The cold-boot recovery is validated under Ubuntu: the journal records `panel id 00 00 00` → a `pm_test=platform` cycle → `80 00 04`. Package 2.72 shortens that cycle; a black interval before Plymouth remains ([measurements](boot-appearance-2026-09-27.md)). Panel refresh policy on the night branch (experimental kernel, not packaged): 60 Hz on the panel's lower drive with Samsung's per-brightness gamma offset after 1 s without frames, steady 30/60 fps content followed, back to 120 on any frame or input; the connector reports `vrr_capable`, so GNOME offers a variable rate. Measured saving of the lower drive: ~180 mA of ~960 mA (−19 %) on a still screen; frame-repeat modes save nothing. A faint blink at drive changes seen by the owner; TE-synchronised writes added, owner check pending |
| Adreno 740 GPU | ✅ | ✅ | measured | Freedreno/Turnip works in games. Chrome and ChatGPT now use hardware ANGLE/Vulkan; ChatGPT also selects native Wayland. Discord gradients and Sheets text are corrected, with improved responsiveness confirmed by the owner. See [graphics validation](chromium-vulkan-rendering.md). Other clients' sporadic GTK repaint artefacts remain a separate issue |
| GNOME/Wayland desktop | ✅ | ✅ | confirmed | Native GDM3 and GNOME 46, without Alpine's greeter-account workaround |
| Tab Companion | — | ✅ | confirmed | 1.0.0 adds the S Pen dock panel, the flashlight brightness slider, the Dualboot page and its quick-settings toggle. Validated on hardware |
| Brightness / blanking | ✅ | ✅ | confirmed | Manual and GNOME automatic brightness work. Samsung's SSC `auto_brightness` stream supplies lux; room lighting tests verified dimming and brightening ([evidence](light-sensor-reference.md)). gnome-settings-daemon +gts9u2 (interim 2.1.1) replaces the controller with an Android-style one (log-lux averages, hysteresis band, debounce, ramps) against the small wobble, and the greeter no longer runs ambient brightness, which raised the panel at every boot; both await the owner's confirmation. Resume reliability is tracked separately below |
| Goodix GT9916 touch | ✅ | ✅ | confirmed | Samsung's 16-byte event layout |
| Power and volume buttons | ✅ | ✅ | confirmed | |
| Internal UFS | ✅ | ✅ | measured | Six LUNs, `sda`–`sdf`. Since v0.18 it also holds the root. Whole-tablet installs reuse `userdata` (`sda34`, 1,007,985,586,176 B) **exactly as it is, creating, deleting and resizing nothing**; split installs add `linuxroot` (entry 35) and only then is the table rewritten, by the split ZIP. On the first boot only the filesystem is resized, with `resize2fs` |
| microSD | ✅ | ✅ | confirmed | Works normally as removable storage on the current UFS installation. Up to v0.17 it also held the `UBTS9U_ROOT` root; those images use a journal and `errors=remount-ro` to tolerate dirty shutdowns |
| WCN7850 Wi-Fi / ath12k | ✅ | ✅ | confirmed | Connected to the network by the owner; SSH in use for development |
| Tailscale / MagicDNS | — | ✅ | measured | Signed TUN module, `tailscale0`, split DNS and the HTTPS login page work on the installed Ubuntu system and survived an authorized normal reboot ([details](tailscale.md)) |
| Wi-Fi identity / DHCP | — | ✅ | measured | NetworkManager uses the validated Samsung EFS Wi-Fi address as its default MAC; the installed connection uses DHCP with that MAC as client ID ([details](tailscale.md)) |
| Bluetooth and A2DP | ✅ | ✅ | confirmed | The unit waits for `bluetoothd`, feeds `btmgmt` correctly and reapplies the native address; controller and A2DP validated |
| 4× CS35L45 speakers and DMICs | ✅ | 🟡 | measured | Native PipeWire, no PulseAudio; requires late ADSP start and `protection-domain-mapper`. The owner initially heard an improvement with Device 2.56's right-channel routing but reported that it reverted after reboot, with some speakers still louder. Measured cause: `alsa-restore` restored a saved mono DAC source after UCM's one-time BootSequence. Device 2.57 reapplies the safe gains and stereo sources whenever Speaker is enabled; restoring stale ALSA state then reloading WirePlumber recovered both channels. An authorized 2.57 reboot also had the right controls, but shutdown had already saved the corrected state, and the journal showed the systemd unit started before a later ALSA restore. Device 2.58 additionally waits for that restore after the sound card appears. After its authorized reboot both right controls remained ASP_RX2, all digital gains were equal at 420 and the audio services were active. The saved state already held ASP_RX2, so the stale-state boot path was validated by a separate restore/reload reproduction rather than by that reboot. Balanced listening is still pending |
| Speaker DSP protection | ❌ | ❌ | measured | Android runs individually calibrated Cirrus protection on four-channel/24-bit TDM. Ubuntu's matching firmware files load, but a controlled single-amplifier preload reported zero VSC/ISC, unset calibration status and incomplete mixer controls; it was turned back off without routing audio through the DSP. Do not enable protection or raise gain without validated per-amplifier calibration |
| Battery | ✅ | ✅ | confirmed | SM5714: percentage, voltage, current and pack temperature |
| USB-PD/PPS charging | ✅ | ✅ | measured | SM5714 TCPM + SM5440 2:1. **25.2–25.5 W** sustained for five minutes with the EP-T4510, die at 49.5 °C and pack at 36.4 °C. The ceiling was the current requested in the PPS contract, fixed at 3000 mA; swept on hardware, the optimum is 3400 (above that `ibus` rises and the power does not, only the die). Adjustable in `/sys/module/sm5440_direct/parameters/pps_op_curr_ma`. Interim 2.1.1: plain 5 V chargers now use their BC1.2 current (the Type-C 500 mA default no longer overrides it) with AICL at 4.5 V, and a charger that dips VBUS while renegotiating (a 100 W laptop charger left the port detached for 19 min) is resynced; only PPS contracts enter direct charging. Physical test with those chargers pending |
| Deep suspend | ✅ | ⚠️ | measured | A 2026-09-09 cycle failed UFS PHY calibration on resume and forced root read-only ([diagnosis](resume-recovery.md)). Folio tests on 2026-09-23 through 2026-09-27 on the installed `7.2.0-rc3-dirty #2` ended with a black screen and an unclean reboot; `s2idle` also failed. Reserved-RAM traces place the failing path at `0000:01:00.0` PCIe Wi-Fi → ath12k → `mhi_sync_power_up()`. A one-shot Wi-Fi isolation let the first attempt resume, then a separate second attempt failed after it was consumed. Package 2.65 isolates the endpoint on every sleep; the owner confirmed three consecutive successful cover/charger/Power repetitions, with three kernel suspend exits and Wi-Fi rebinds in the journal. Longer-term reliability and the underlying MHI/reset mechanism remain open ([log](porting-log.md)) |
| Cover switch | ✅ | ✅ | confirmed | Closing the cover blanks the screen and opening it wakes the tablet. It is **not** a Hall sensor: the Wacom digitizer reports the cover in a `0x0d` notification packet, bit 7 of `0x0a`, and the driver publishes `SW_MACHINE_COVER` and `SW_LID` from it. logind gets a 5 s `HoldoffTimeoutSec` so the lock screen does not swallow the first event after a resume |
| Accelerometer and auto-rotation | ✅ | ✅ | confirmed | SSC exposed to GNOME. `iio-sensor-proxy` no longer spins: libssc's synchronous wait blocks in `poll()` instead of iterating the context without blocking. 1 tick per 2 s against 199, and 48.9 °C against 94.7. The owner confirmed by rotating the tablet that rotation still works after the change |
| LSM6DSO gyroscope | ✅ | ✅ | measured | The same SSC channel. The LSM6DSO hangs off **SPI** (`bus_type=3`, `bus_instance=1`) |
| AK0991x compass | ✅ | ✅ | measured | **On the SSC's I²C, and working**: `bus_instance=2`, 0x0c, `dri_irq_num=89`, real rail `/pmic/client/sensor_vddio`. `monitor-sensor` gives a live heading (127–134°) once claimed. A trap when checking it: the interface is on the `/net/hadess/SensorProxy/Compass` object, not on `/net/hadess/SensorProxy`, and claiming sensors over SSH needs a temporary polkit rule because the session is not "active" |
| CPU frequency scaling | ✅ | ✅ | measured | It had never probed: `qcom-cpufreq-hw` needs its interconnect paths, and `INTERCONNECT_QCOM_OSM_L3` was a module in a port that installs no module tree, so all eight cores ran at a fixed clock with no governor. Built in, `schedutil` takes over |
| USB gadget / RNDIS | ✅ | ⏳ | inherited | |
| USB host, HID and storage | ✅ | ✅ | confirmed | With and without external power |
| USB-C DisplayPort | ✅ | ✅ | confirmed | Video output and GNOME Settings reconfiguration work with the tested HDMI monitor. Physically confirmed at 1080p and 1440p, 60/49.964 Hz, rotated and repositioned left, with confirmation on the tablet and normal touch/brightness. The final capture recorded six Apply calls, three persistent applications, zero userspace HOTPLUG uevents and zero atomic/page-flip/link/SMMU errors |
| RTL8153 Ethernet | 🟡 | ⏳ | inherited | Enumerates and loads firmware; real link and traffic still missing |
| UAS | ❓ | ❓ | assumed | Never tested: no drive with a UAS interface was available |
| STK31610 ambient light | ❌ | ✅ | confirmed | One UI uses the SSC `auto_brightness` datatype. Selecting it in libssc produces live lux using the original firmware; GNOME dimming and brightening were verified with room lighting. The physical `ambient_light` endpoint was the wrong standalone stream ([evidence](light-sensor-reference.md)) |
| Proximity | — | — | — | The X910's stock SSC firmware does not instantiate the sensor |
| S Pen: writing (Wacom I²C 0x56) | ❌ | ✅ | confirmed | Our own driver: hover with distance, pressure 0–4095, tilt ±63 and the side button. Automatic attach, ~440 Hz and correct rotation in all four orientations. Leaving range is also synthesised from silence (a 250 ms timer): without it the controller went quiet when the pen was moved away and `BTN_TOOL_PEN` stayed at 1 until reboot |
| S Pen: docking and orientation | ❌ | ✅ | confirmed | The driver claims TLMM GPIO137 (`PDCT`), publishes `SW_PEN_INSERTED` and sysfs attributes. The owner confirmed removal/reinsertion and both orientations. The Wacom IRQ stays live to refresh the direction even when coordinates are filtered with the pen docked |
| S Pen: battery and charging | ❌ | ✅ | measured | On docking, the kernel automatically sends enable/start/keep-on. The dock delivers a discrete state and the Samsung GATT delivers a real percentage: 100 %, 90 % and 80 % were measured across different connection/charge cycles |
| S Pen: BLE pairing | ❌ | ✅ | confirmed | The Wacom command 0xea opens the advertisement on docking. The service accepted the pen-initiated authorisation and confirmed `Bonded`, `Paired`, `Trusted` with no interaction. Docked it always uses Mode `0x10`. Tab Companion validates real GATT, discards cached percentages and replaces an unusable bond. Companion 1.4.6 repairs a disconnected stale bond after remote features were off at least 15 seconds, including when the pen is docked later; one earlier live repeat reported GATT readiness by the 19-second observation. Pairing allows one bounded retry, then asks for a physical reinsert. The app distinguishes an active pairing window from an expired one and reports connected/ready only after live GATT validation. After the owner's reinsert, BlueZ showed paired and connected and the gesture service became ready; the exact reboot sequence has not yet been repeated on 1.4.6 |
| S Pen: gestures and pointer | ❌ | ✅ | confirmed | The BLE single/double/long gestures and the six movements were confirmed before 1.4.2. The pointer enables the raw sensor at ~24 Hz, discards the lengthwise X roll and projects gyro Y/Z with gravity to compensate for the pen's roll. After the visual test both axes were inverted and X uses a 1.6× gain. In Pointer mode, `BTN_STYLUS` produces a held `BTN_LEFT` for click and drag, with a safety release. One capture produced 621 `REL_X/REL_Y` events. With 1.4.2 installed, the owner confirmed no side-button gesture while the Wacom cursor was visible, that the mapped gesture still worked out of range, and that pointer click still worked near the screen. BLE movement during hover and persistence through a reboot remain untested |
| Touch: an area that only answers the pen | — | ❌ | **open** | Intermittent. A region stops accepting new finger touches; a drag started outside does cross it. The S Pen's stuck proximity flag was ruled out as a sufficient explanation: with the flag pinned and verified, there was no dead zone. Undiagnosed; `work/catch-dead-zone.sh` decides whether the touches reach the kernel |
| EF-DX920 pogo keyboard (STM32 I²C 0x2a) | ❌ | ✅ | confirmed | Requires V37 on the MCU. Measured: Galaxy AI 760, DeX 701, Finder 710, Settings 709, and Fn+F1–F11: 757, 758, 759, 705, 254, 172, 224, 225, 113, 114 and 115. Fn+F12 produces no raw event. Tab Companion keeps Fn+F6–F11's home/brightness/volume by default and can restore every value. The owner confirmed the Caps Lock light now persists after an isolated press and while typing immediately, with no lost letters; validation is specific to EF-DX920 ([details](../packaging/ubuntu-gts9u-device/usr/share/doc/ubuntu-gts9u-device/pogo-keyboard.md)) |
| Other EF-DX900/910/915/925 covers | ❌ | 🟡 | measured | The X910's official DTS declares all five models. The driver already tells the identifiers and VERSION apart, and the app publishes name/model and adapts the AI row. Only the DX920 is available: enumeration, special keys and touchpads of the other four still await real hardware. An EF-DX925 owner reports a dark backlight and no Fn+F12 ([#8](https://github.com/agcarbajo/ubuntu-galaxy-tab-s9-ultra/issues/8)): Samsung's X910 DT raises the MAX77816 to 5.14 V (`stm32,booster_power_models = <0xf9 0xd3>`) for the DX915/DX925 and this driver never did; the raise is now in the source, unvalidated |
| Fingerprint: EL721/UDFPS infrastructure | ❌ | ✅ | measured | Automatic secure startup after Ubuntu boot, authenticated encrypted template storage, touch-triggered illumination and sensor-aligned rotation handling are validated. The paired fprintd/PAM packages pass APT dependency checks and are included together in future builds. The secure DMA owner is boot-only and must not be restarted in place. Details in [fingerprint-reader.md](fingerprint-reader.md). **Development unit only (2026-10-17):** the published 1.3.0 image has no Android secure runtime under `/var/lib/ubuntu-gts9u` and its packaged `calib.dat` is this unit's calibration, so two other owners report no reader ([#8](https://github.com/agcarbajo/ubuntu-galaxy-tab-s9-ultra/issues/8), [#9](https://github.com/agcarbajo/ubuntu-galaxy-tab-s9-ultra/issues/9)). Device 2.85 adds `ubuntu-gts9u-fingerprint-provision`, which reads the TAs from `apnhlos`, the calibration from EFS and the daemons from `super`; not yet validated on any unit |
| Fingerprint: enrolment, verification and GDM | ❌ | ✅ | confirmed | The owner confirmed enrolment/deletion/re-enrolment through Ubuntu Settings and Tab Companion, correct acceptance and rejection, identification with a single held touch, GDM login and screen unlock. Both saved fingers work after reboot/resume; rotation, password fallback and portrait keyboard overlap handling were validated. Functional enrolment/matching accepted on 2026-09-03, but optical presentation has an open visual regression: the owner still sees pre/post-capture darkening with Device 2.60 / overlay 18 and libfprint gts9u49, although the interval may be slightly shorter. This timing candidate is not accepted as a visual fix |
| Haptics | ❌ | ✅ | confirmed | The stock DTS identifies a `dc_vibrator` COINDC on TLMM GPIO18 and mainline publishes it as `gpio-vibrator`/`FF_RUMBLE`. The owner confirmed the motor and the on-screen keyboard; Tab Companion offers 24/42/66 ms pulses. Notifications vibrate optionally, and a real test measured GPIO554 active for 64.5 ms |
| Flash / torch | ❌ | ✅ | observed | PM8550 SID 1, channels 0+1 grouped by `leds-qcom-flash`; real illumination observed in strobe and torch modes. The **Flashlight** quick-settings tile is installed, active and physically tested, with a brightness submenu and state shared with the shortcut actions |
| Cameras | ❌ | 🟡 | observed | All four sensors take pictures and go through `libcamera` simple plus the software ISP, appearing as exactly four normal, named V4L2 cameras. GNOME Camera, Chrome WebRTC and OBS opened and switched between all four with changing video, including after a cold boot; the main rear focuses with its DW9808. Switching between sensors is closed. Factory calibration and automatic photographic flash remain open |
| Modem | — | — | — | Not applicable to the Wi-Fi model |

### Cameras and flash: the exact scope of the validation

Enumeration was not taken as proof. Each physical link was configured
separately towards `msm_csid0` → `msm_vfe0_rdi0` → `/dev/video0` and a full
frame was saved. The observed relationship is:

| Lens | Sensor / subdevice | CSIPHY | Captured format |
|---|---|---|---|
| main rear | HI1337 `1-0021`, `/dev/v4l-subdev32` | `msm_csiphy1` | 4128×3096 RAW10, 16,000,128 bytes |
| wide rear | HI847 `0-0021`, `/dev/v4l-subdev34` | `msm_csiphy2` | 3264×2448 RAW10, 9,987,840 bytes |
| main front | HI1337 `3-0020`, `/dev/v4l-subdev31` | `msm_csiphy4` | 3408×2556 RAW10, 10,919,232 bytes |
| wide front | HI1337 `9-0021`, `/dev/v4l-subdev30` | `msm_csiphy5` | 4000×3000 RAW10, 15,024,000 bytes |

`/dev/video0` is the common capture node: on its own it identifies no lens; the
sensor is chosen by changing the media graph's links and formats. On top of
that layer, `libcamera` 0.7.2 is packaged with the `simple` pipeline, the
software ISP and HI1337/HI847 gain helpers. The tuning applies a RAW10
pedestal, AE, grey-world AWB and a conservative colour matrix. After 150
convergence frames, all four RGB outputs showed usable exposure and whites and
greys free of the magenta cast of the initial conversion:

- [wide front](../work/resultado-frontal-angular.jpg);
- [main front](../work/resultado-frontal-principal.jpg);
- [main rear](../work/resultado-trasera-principal.jpg);
- [wide rear](../work/resultado-trasera-angular.jpg).

The ISP's scaling now preserves the sensor's full rectangle: it uses a centred
*contain* fit with black padding when the requested ratio does not match,
instead of cropping the sides to fill the output. The base V4L2 interface is
1280×960 (4:3); a client wanting 16:9 can apply its own crop-and-scale
afterwards. The main rear still has a naturally narrower optical field than the
ultra-wides.

The main rear links the DW9808 actuator `2-000c` as the HI1337's lens. The
driver exposes `focus_absolute` 0–1023, and the software IPA does a coarse
contrast sweep and then a fine one before holding the best position. Under
continuous light, the text on a banknote was legible in both GNOME Camera and
OBS.

`/dev/udmabuf` is handed to `video` through udev. PipeWire keeps the four
libcamera sources and four `v4l2-relayd` processes connect them on demand to
`/dev/video20`–`23`, created by a patched, signed `v4l2loopback` built against
the exact kernel. The cameras are named `GTS9U-Front-Ultra-Wide`,
`GTS9U-Front-Main`, `GTS9U-Rear-Main` and `GTS9U-Rear-Ultra-Wide`; they need no
scenes and no per-user configuration.

The four sensors share CAMSS/ISP, so the relays serialise their inputs. If an
application opens the new camera before closing the previous one, the new relay
asks to pre-empt the current owner and waits for libcamera to have released
CAMSS. The media links are reset before each configuration, and
`v4l2loopback`'s output queue survives the consumer's negotiation. The lock's
owner is rewritten from offset zero: without that detail the file accumulated
NUL gaps and the next relay could not discover whom to signal, leaving a black
or frozen image.

The relays used to cost 2.4 cores at idle, with the four GStreamer pipelines
running a full-resolution conversion whether or not anyone was watching. Their
caps are now 640×480 and the splash is converted once and frozen: 32 % → 2.5 %
CPU, and about 58 °C → 40 °C, with the four cameras still available.

Chrome enumerated only those four cameras and opened each at 1280×720 through
WebRTC. Three consecutive rounds required more than a second of media time and
changing pixels between samples two seconds apart; all twelve openings passed.
After another cold boot the first consumer repeated 4/4 with 2.030–2.034 s and
98.76–100 % changing pixels in the available scene. The standard V4L2 selector
of a completely empty OBS profile showed the same four and captured each of
`/dev/video20`–`23`. Two captures three seconds apart per camera changed
between 20.04 % and 31.12 % of the preview's pixels, so they were not cached
images. The packaged plugin hides only the internal `Qualcomm Camera Subsystem`
RAW endpoints and fixes the case where the `by-id`/`by-path` directories do not
exist, which used to end in `SIGSEGV`.

Discord in Chrome also enumerates the four correct V4L2 identifiers. Its
preview selector, as observed, internally keeps the default `/dev/video20`
stream even when the label changes to a rear one; that same Chrome immediately
opens those rear cameras by their exact `deviceId` in WebRTC. This is recorded
as behaviour of that Discord interface, not as an alias or a camera missing
from the system; no userscript or per-profile configuration is installed to
paper over it.

Real boots end with four nodes, four relays and the four PipeWire sources
usable before a graphical login. The owner's account keeps its systemd manager
through lingering; its name and UID are resolved on every boot and written into
a drop-in under `/run`, never into the packaged unit. The service watches
PipeWire's real PID: if it changes, it destroys and recreates the whole set of
relays rather than leaving active V4L2 nodes that only deliver black.

The post-reboot captures showed balanced channels on both front cameras and a
moderate green cast on neutral surfaces lit by the rear flash. The rear scene
was dominated by red and brown objects, so grey-world AWB can skew; no global
matrix was applied, as it would have degraded other lighting. Factory
calibration stays open until a neutral and colour chart is measured under
several controlled illuminations.

The flash was verified on both of its hardware routes. The strobe was armed
through the V4L2 flash class and fired during one capture; the torch kept both
channels on during another. Both images show reflections and lighting absent
from the capture without light.

For daily use, GNOME loads the `flashlight@ubuntu-gts9u` system extension and
shows **Flashlight** in quick settings (`Super+S`). The tile uses continuous
light at a conservative 128/255, reflects the LED's real state and switches it
off when disabled. `gts9u-flashlight on|off|toggle|status` is also available
and needs no `sudo`. Udev grants the `video` group write access to `brightness`
only: strobe, timeout and faults remain `root` controls. A suspend hook forces
level zero so the LED cannot be left on inside a cover.

After a reboot caused by a stuck media session, 120 frames of RAW video, 60
encoded/decoded VP9 frames and 30 frames from each of the four PipeWire sources
were repeated. Later validations with GNOME Camera and OBS confirmed
orientation on all four: the monitor upright on the front cameras and the
banknote upright on both rear ones. The main rear additionally showed
close-range detail once autofocus converged.

## Ubuntu's risks: how they turned out

The five risks anticipated before the first boot, with what actually happened.

1. **UCM — resolved.** The X910's own profile coexists with Ubuntu's
   `alsa-ucm-conf` without conflict; it installs into `conf.d/sm8550/` and
   `Qualcomm/sm8550/GTS9U/` and takes priority.
2. **PipeWire against PulseAudio — resolved in PipeWire's favour.** PulseAudio
   was not needed: native PipeWire exposes the four CS35L45s and the DMICs. The
   boot orders the panel recovery before the ADSP and refreshes WirePlumber
   when `controlC0` appears; two consecutive reboots left `HiFi`, speaker and
   microphone active, with 351,781 and 351,547 non-zero samples.
3. **`initramfs-tools` — resolved, with work.** It meets the three hard
   requirements, but only after forcing `COMPRESS=lz4`, correcting `MODULES`
   and pruning udev's database to fit in `init_boot`.
4. **AppArmor — never showed up.** The panel recovery and ADSP start services
   write to `/sys/power` and to `remoteproc` with no profile blocking them.
   AppArmor has not been touched.
5. **Sensors — confirmed as the anticipated gap, and resolved.** `pd-mapper`
   does exist in Ubuntu (`protection-domain-mapper`), but `libssc` and
   `hexagonrpcd` do not. Packaging them was necessary but not sufficient: three
   more fixes were needed, all in the repository and none specific to Ubuntu.
   See "Auto-rotation: the four obstacles" in the porting log.

### Measured support: the EF-DX920 keyboard cover

v0.9 reproduces Samsung's state machine: QUPv3 SE15, VDDO, SE4's MAX77816, both
IRQs and entering/leaving the ROM bootloader. The STM32 moved from the old
application `00 34 00 34` to the X910's official image `00 37 00 37`; its
52,132 bytes were read back and compared before starting it. Without the extra
reset after VDDO — which the stock does not do — the controller announces model
`0xd6` and Linux registers `Book Cover Keyboard Slim (EF-DX920)`. The device
only exists while the real model is present, so GNOME does not lose
auto-rotation to a phantom keyboard. The stock application phase also answers
with version, mode, CRC and the expected absence of a touchpad. The right
sequence — read VERSION inside the IRQ and defer the rest by 10 ms — unblocked
the keystrokes: `evtest` measured real presses and releases.

That first success at 400 kHz did not survive the next reboot: under typing,
dozens of GPIO62s appeared, along with NACK `-6`, timeouts and `event3` being
recreated. Forcing SE15's runtime PM to `on` did not change the pattern, so
autosuspend was ruled out. The timing difference showed transactions and
retries of ~230–250 ms on the bad boot. Reducing only SE15's
`clock-frequency` to 100 kHz removed the idle storm across three consecutive
boots and after a driver rebind, but did not survive sustained typing: the
owner saw stuck keys again and the journal accumulated `-110`, NACKs, resets
and GPIO62 pulses. The frequency stands as an idle improvement, not as the root
cause.

Moving GPIO75's logical read from the thread into the hard IRQ did produce a
significant stable window: 2,046 transitions over more than eight hours,
`keys_down=0` and correct physical reconnection. A first reboot took another 61
transitions. The reboot after that, however, brought stuck keys back and
stopped input with the same `boot`, `vendor_boot` and DT frequency. That test
therefore proves no definitive root cause: what changes is the STM32/keyboard's
cold state or the transport's timing phase, not the images.

The later investigation changed the conclusion. A complete, strictly read-only
dump of the STM32's 64 KiB gave SHA-256
`8937281d2efa08400390f9a2b02e40ca914b634e646d6dd544980c38464533ef`, contains
`00 34 00 34` at `0x200`, and contains no copy of V37. It is a coherent ARM
image and its strings explicitly identify `TabS9(STM32G0) Series -> V34`; V34 is
therefore neither a marginal read nor evidence of corruption.

From that it was inferred that One UI used V34 and that the gap was in our cold
initialisation. **That was a leap**: the image being valid says nothing about
who put it there. The project's only blob — the X910's official one, the same
pmOS packages — is V37, and it is what session 8 programmed to get the first
real keystrokes. The MCU had gone back to V34 on its own.

Reprogramming it to V37 with the driver's own updater restored the keyboard
instantly and survived a cold boot: `0xd6` at 4.5 s, application initialisation
at 7.6 s, real typing by the owner and correct physical reconnection of the
cover. **What** returned the MCU to V34 has still not been measured; the most
likely candidate is Samsung's `stm32_pogo_v3.ko` under One UI or Ubuntu Touch,
so booting those systems may degrade it again. Recovery is one command:

```
sudo env GTS9U_ALLOW_POGO_FLASH=YES \
  /usr/libexec/ubuntu-gts9u-pogo-firmware-update
```

The ROM command `GO 0x08000000` was also tried without writing flash, first
alone and then with VDDO/MAX77816 active and 100 ms of settling. The bootloader
accepted both jumps, but the application still did not raise DATA or announce
`0xd6`; GPIO62 kept pulsing every ~2.126 s. That was the V34 application, which
the mainline driver does not know how to talk to. The final source went back
exactly to the driver of the last known good state (`504ff29`). Automatic
writes to the accessory remain blocked: they require the explicit
`GTS9U_ALLOW_POGO_FLASH=YES` guard and the service stays masked, so no MCU
programming happens during boot.

## Inherited invariants that cannot be broken

- Critical providers **built in**; only ath12k/ath12k_wifi7 as isolated signed
  modules, and always from the same build as `boot`.
- Changing the DTS means rewriting `vendor_boot`.
- Do not re-enable `lpass_ag_noc`: it caused hangs, and audio works without it.
- Keep the DisplayPort HPD deferred until after the panel's cold-boot recovery.
- Wi-Fi with the official firmware and the QRD BDF **with** its ELF wrapper.
  Samsung's HMT.2.0 BDF crashes the HMT.1.1 amss and must be neither mixed nor
  stripped of its ELF.
- Do not add improvised MMIO/ioremap reads to diagnose probes.
- Never write the PIT, EFS, persist, modem/modemst or the calibration
  partitions.

### 2026-10-01: audio startup and camera list acceptance

Device 2.83 includes the outcome-checked audio startup recovery introduced in
2.81. Two real test reboots automatically exposed UCM HiFi and the board speaker
sink; the owner confirmed speaker playback and camera capture without recovery
commands. The camera list initially also exposed four compatibility loopbacks as
(V4L2) PipeWire inputs. The final configuration filters only the board's named
virtual relays from PipeWire, leaving the native four sources and direct V4L2
endpoints available. A direct relay delivered five frames, the actual Lua rules
passed native/relay/other-loopback/USB-path scope checks, and the owner confirmed
that the duplicate entries disappeared while the usual cameras still work.
The kernel and fingerprint modules were retained unchanged. These checks cover
startup recovery and enumeration, not any new speaker DSP calibration or external
USB-camera hardware test. Full evidence: [audio startup](audio-startup.md).
