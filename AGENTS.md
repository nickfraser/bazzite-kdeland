# Agent Instructions

## Package Versions

Prefer the latest available package versions. Reproducible builds are valuable,
but pinning packages also creates maintenance work, leaves fixes behind, and can
cause related components to drift apart.

Pin a package only when a newer version demonstrably breaks the image or its
supported workflows. Document the failure and revisit the pin after upstream
updates so it can be removed when no longer needed.
