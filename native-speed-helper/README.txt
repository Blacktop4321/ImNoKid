RIMOSPOOF NATIVE SPEED FOR WINDOWS

Use RimoSpoof with the separately signed Locus Speed Helper. The helper
is an XCTest runner. Tapping its icon alone does not start the service.
Use a test device where an incorrect location will not affect anyone
depending on live location or emergency alerts.

SETUP
1. Extract the kit. Keep Start-Native-Speed.cmd, Start-Native-Speed.ps1
   and Find-Speed-Helper.py together in a trusted folder.
2. Sign and install RimoSpoof and Locus-Native-Speed-Helper-unsigned.ipa
   with your sideloading tool. Enable Developer Mode and trust the developer.
   Use the updated helper for altitude, accuracy and speeds up to 350 m/s.
3. On Windows, use Python 3.12 or newer with pip and install the Apple
   Mobile Device Service. Unlock the iPhone, connect it by USB, and trust
   this computer. Connect only the intended phone.
4. Double-click Start-Native-Speed.cmd. The launcher installs
   pymobiledevice3==11.24.0 into the selected Python environment if a
   different version or none is present. It discovers the signed helper,
   mounts the developer disk image and starts XCTest. Keep the window open
   and the cable attached for the supported setup.
5. In RimoSpoof, stop any current simulation. Open Settings > Movement >
   Location engine, select Native Speed and tap Check native speed helper.
   Once Ready appears, start a test route. In Movement check compare Speed
   sent to helper with iOS reported speed and the update time.
6. Tap Stop in RimoSpoof before closing the launcher or disconnecting.
   If clearing fails, reconnect the helper and tap Retry clear. Verify
   that a fresh real fix has returned. If a simulated fix remains after
   losing access to the helper, restart the iPhone and check again.

WINDOWS TROUBLESHOOTING
From Command Prompt in the extracted folder, check the launcher without
installing packages or contacting the phone.

    Start-Native-Speed.cmd -CheckOnly

The check reports which Python version works and whether the pinned
dependency is present. A passing check can still require a download on
normal startup. It cannot verify device trust, signing or helper readiness.

The launcher checks these private runtimes before looking for py.exe,
python.exe and python3.exe on PATH. The first two paths are relative to
the launcher folder.

    .venv\Scripts\python.exe
    runtime\python.exe
    %LOCALAPPDATA%\RimoSpoof\Python\python.exe

A broken py -3 or outdated interpreter is skipped. If only Python 3.10
is present, install Python 3.12 or newer from python.org. To isolate the
kit with Python 3.12 already registered, run py -3.12 -m venv .venv in
the launcher folder before starting.

If the signing tool changed both the name and identifier, or more than one
helper matches, provide the exact installed bundle ID. Replace the example.

    Start-Native-Speed.cmd -RunnerBundleId com.example.signed.xctrunner

CONNECTION AND LIMITS
The Windows launcher starts the developer session. RimoSpoof talks to
the helper on the iPhone at 127.0.0.1 port 8100. If you previously kept a
session running after unplugging the cable, that does not establish a
fresh start after a reboot. Reconnect and launch again if needed.

Coordinates mode uses LocalDevVPN and sends latitude and longitude. Its
Device IP is usually 10.7.0.1, separate from Tunnel IP 10.7.1.1.

Native Speed supplies location, speed and course. The helper does not
simulate Core Motion activity. iOS may mark these readings as simulated.
Movement check reports readings received by RimoSpoof. Life360 can
interpret them differently. Drive recognition remains unverified.

BUILD INPUTS AND LICENSES
Locus from ChrisMack32/Locus, MIT, pinned at
83c8fb324983728e8f44759cfd834dc637ee38b5, with modifications.
Helper from Appium/WebDriverAgent, BSD, pinned at
2e98ac0ad4dbc99ab7c8bb01b7216fde252afb54, with location-only HTTP routes,
disabled screenshot streaming and loopback binding. The helper app
includes its BSD license.
