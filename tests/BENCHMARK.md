# Desktop optimization benchmark

Run the existing regression suite with `python3 tests/run_tests.py`.
Run the deterministic benchmark with `python3 tests/run_tests.py --benchmark`
(defaults to Dynamic), or `MOTIONCUES_PATTERN=simple python3 tests/run_tests.py --benchmark`.
Use the equivalent environment-variable syntax on your operating system.
For comparison with a previous release, extract that release and set
`MOTIONCUES_PLUGIN_DIR` to its plugin folder when invoking the benchmark.

The benchmark uses a mocked Libra Colour (1264 × 1680 pixels), 45-pixel
book margins, four medium dots per edge and normal sensitivity.
Each rate has an eight-second quiet warm-up, then ten seconds of quiet
input and ten seconds of synthetic changing acceleration. It reports
application-side requests and requested rectangle area (including overlap),
not physical panel refreshes, power draw, motion sickness benefit or wear.

## v0.5.0 vs v0.5.5

| Rate | Trace | Sensor reads | Margin queries | Region requests | Requested pixel area |
| --- | --- | --- | --- | --- | --- |
| 4 Hz | Quiet | 200 → 100 | 200 → 20 | 0 → 0 | 0 → 0 |
| 4 Hz | Moving | 200 → 199 | 200 → 40 | 80 → 160 | 1,356,722 → 916,258 |
| 10 Hz | Quiet | 200 → 100 | 200 → 20 | 0 → 0 | 0 → 0 |
| 10 Hz | Moving | 200 → 199 | 200 → 100 | 192 → 378 | 3,017,584 → 1,909,110 |
| 20 Hz | Quiet | 200 → 100 | 200 → 20 | 0 → 0 | 0 → 0 |
| 20 Hz | Moving | 200 → 199 | 200 → 198 | 352 → 350 | 5,390,864 → 4,339,394 |

Smaller rectangles may increase the number of requests at lower frame
rates. The animation region budget is at most four per candidate frame,
and shrinks at higher rates to preserve the previous 40-requests/sec
nominal peak. KOReader and the E Ink driver determine the actual refreshes.
The energy tradeoff must be verified on hardware.

## v0.6.0: Simple vs Dynamic and margin override

Dynamic now aligns dots when vertical motion dominates and staggers them
when horizontal motion dominates. Keep in Margins remains on by default.
To compare with unrestricted margins, use
`MOTIONCUES_KEEP_IN_MARGINS=off python3 tests/run_tests.py --benchmark`.
Add `MOTIONCUES_PATTERN=simple` to benchmark the other pattern.

| Rate | Dynamic: margins on | Dynamic: margins off | Simple: margins on | Simple: margins off |
| --- | --- | --- | --- | --- |
| 4 Hz | 2,360,597 | 4,551,764 | 916,258 | 1,103,610 |
| 10 Hz | 5,001,389 | 9,027,837 | 1,909,110 | 2,164,683 |
| 20 Hz | 11,416,674 | 24,942,982 | 4,339,394 | 5,419,448 |

Values are summed requested rectangle pixel areas during the ten-second
mock motion trace. All four configurations produce zero animation refreshes
after settling. Disabling containment avoids querying document margins,
but broadens the update area; panel behavior and battery life need
physical testing. Dynamic continues to use a maximum of four regions per
candidate frame at 4 Hz and two at 20 Hz.

## Suggested hardware regression checks

- **Libra Colour:** Check calibration, active motion after a stationary
  interval, each refresh rate (particularly 4 and 20 Hz), page turns,
  suspend/resume, rotations, menu and gesture actions.
- **Phone mode:** Verify phyphox connection, disconnect/reconnect and
  setup on a compatible device, preferably Clara Colour if available.
- **Patterns:** Switch between Simple and Dynamic, test narrow margins, all sizes and Simple counts; verify exactly four dots per edge in Dynamic after motion settles; verify dots appear and disappear at the edges, stay in book margins when containment is on, and move into the wider edge area when off.
- **Display:** Check for residual dots, flashing, stuttering and ghosting
  at low and high refresh limits, with both Fast and UI modes.
- **Battery:** Compare Simple and Dynamic under the same brightness, book,
  margin, temperature and radio settings, using equal-duration quiet and
  moving sessions. Repeat runs before claiming measured improvements.

The quiet-mode sensor interval is 100 ms after four quiet seconds,
vs 50 ms during calibration and detected motion. Phone data collection
retains its existing cadence while connected. No forced full-screen
cleaning or low-level panel controller changes were introduced.
