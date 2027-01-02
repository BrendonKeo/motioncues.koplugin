# Changelog

## v0.6.1

This is a minor bug-fix and refinement release.

- Corrected Dynamic Mode pattern behavior so dots move together, remain visible on both edges and respond consistently to changes in direction.
- Increased dot sizes in Simple and Dynamic Mode for better visibility.
- Removed Simulated Movement because it could cause KOReader crashes.
- Added a Wi-Fi enable prompt when switching to the phone motion source.

Existing preferences are preserved when upgrading from v0.6.0.

## v0.6.0

- Introduced Dynamic Mode as the default: four dots per edge at rest; additional, dispersed dots appear, resize and disappear in response to motion. Horizontal motion staggers the dots, while vertical motion aligns them in single columns.
- Retained the original Simple Mode with adjustable dot count.
- Added Keep in Margins for both patterns, on by default. Off is recommended for unrestricted movement within the outer 10% of each screen edge, including zero-margin books; dots may cover text.
- Placed Dynamic on the left of the cue pattern selector and added the version to the top right of the settings window.
- Preserved the v0.5.5 power and display optimizations, 4 Hz default, saved preferences, gesture actions, onboard sensing and Wi-Fi phone support.

Desktop regression tests passed, and I verified this update on Kobo hardware.

## v0.5.5

- Reduced native accelerometer polling from 20 Hz to 10 Hz after sustained quiet motion, with automatic return to 20 Hz when movement is detected.
- Reduced requested display area by refreshing only changed dot regions and bounding the number of requests at higher refresh rates.
- Reduced redundant layout queries, simulated frame computation and quiet-motion pixel jitter.
- Improved coordination with page updates and paused sensor work when margins cannot safely display cues.
- Kept the existing settings, gesture actions, 4 Hz default and Wi-Fi phone support.

Desktop regression tests passed. Hardware battery life, ghosting and motion responsiveness still need verification.

## v0.5.0

- Redesigned settings into a single window with inline advanced pages, phone address editor, setup guide and QR code.
- Added sliders for refresh rate, dot size and sensitivity, with default labels.
- Changed the default refresh rate to 4 Hz and placed the battery warning beneath its slider.
- Added assignable gestures to toggle Motion Cues and open quick settings.
- Improved navigation with prominent back and close controls.
- Preserved existing preferences, onboard sensing and Wi-Fi phone support.

## v0.4.0

- Added a phone setup guide and offline phyphox download QR code.
- Added battery guidance for higher refresh rates.
- Included onboard accelerometer and Wi-Fi phone support, calibration, persistent enable state and simulated movement.
