#!/bin/bash
#
# Builds the DocC documentation of SwiftSMB, SwiftSMBAVFoundation and SwiftSMBEXIFKit as one static website.
#
#   ./build-docs.sh [output-directory] [extra swift-docc-plugin arguments]       (default directory: .build/docs)
#
# HOSTING_BASE_PATH is the path the site is served from; GitHub Pages serves it at /SwiftSMB. Set it to an empty
# string to serve from the root of a domain, for example when previewing with `python3 -m http.server`.
#
# The EXIFKit trait is needed for the SwiftSMBEXIFKit module to have any content. The native build system is
# needed because swift-docc-plugin's default one (swift-build) extracts the API of every header in the package's C
# target, which includes headers of platforms other than the current one.

set -euo pipefail
cd "$(dirname "$0")"

OUTPUT="${1:-.build/docs}"
BASE_PATH="${HOSTING_BASE_PATH-SwiftSMB}"

# Adds the swift-docc-plugin dependency to Package.swift; consumers of the package never see it.
export SWIFTSMB_DOCS=1

mkdir -p "$OUTPUT"

swift package --build-system native --traits EXIFKit --allow-writing-to-directory "$OUTPUT" generate-documentation \
    --target SwiftSMB \
    --target SwiftSMBAVFoundation \
    --target SwiftSMBEXIFKit \
    --enable-experimental-combined-documentation \
    --transform-for-static-hosting \
    --hosting-base-path "$BASE_PATH" \
    --output-path "$OUTPUT" \
    "${@:2}"

# The site has no page of its own at its root. Send visitors to the SwiftSMB module, and keep the application shell as
# 404.html, so that GitHub Pages renders links to pages that don't exist in DocC's own "not found" page.
cp "$OUTPUT/index.html" "$OUTPUT/404.html"
cat > "$OUTPUT/index.html" <<'HTML'
<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<title>SwiftSMB Documentation</title>
<meta http-equiv="refresh" content="0; url=documentation/swiftsmb/">
<link rel="canonical" href="documentation/swiftsmb/">
</head>
<body>
<p><a href="documentation/swiftsmb/">SwiftSMB Documentation</a></p>
</body>
</html>
HTML
