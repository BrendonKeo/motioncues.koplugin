# Release checklist

1. Update the version in `_meta.lua`, `main.lua`, README and CHANGELOG.
2. Run `python3 tests/run_tests.py` and verify changes on Kobo hardware.
3. Commit the updated source to the existing repository.
4. Package the plugin directory:

   ```sh
   zip -r motioncues.koplugin-v0.6.1-final.zip motioncues.koplugin
   ```

5. Publish a GitHub release with the matching version tag and attach the installable ZIP. Use the changelog for release notes.
6. Keep the `koreader-plugin` repository topic for Storefront discovery and verify the listing after its catalog refreshes.
