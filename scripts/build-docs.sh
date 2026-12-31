#!/bin/bash

set -euxo pipefail

HOSTING_BASE_PATH="swift-slack"
OUTPUT_DIR="docs/${HOSTING_BASE_PATH}"

rm -rf "$OUTPUT_DIR"
mkdir -p "${OUTPUT_DIR}"

# Document trait-gated API such as HummingbirdAdapter, which is off by default.
# Combined documentation builds each product with its dependencies' documentation
# available, so articles can link to symbols and articles in the modules they
# depend on, and merges the products into one archive.
swift package --enable-all-traits --allow-writing-to-directory "${OUTPUT_DIR}" \
    generate-documentation \
    --enable-experimental-combined-documentation \
    --output-path "${OUTPUT_DIR}" \
    --product SlackKit \
    --product SlackApp \
    --product SlackClient \
    --product SlackBlockKit \
    --product SlackBlockKitDSL \
    --disable-indexing \
    --transform-for-static-hosting \
    --source-service github \
    --source-service-base-url https://github.com/ainame/swift-slack/blob/main \
    --checkout-path "$(pwd)" \
    --hosting-base-path "${HOSTING_BASE_PATH}"

# The landing page replaces DocC's root page, which has no content of its own.
cp site/* "${OUTPUT_DIR}/"
