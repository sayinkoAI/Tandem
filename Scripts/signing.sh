# Sourced by both build paths. Fail before building if the signing key is unavailable.
identity="${RELEASE_IDENTITY:-Tandem Release Signing}"
if [ -n "${CODE_SIGN_IDENTITY:-}" ] && [ "$CODE_SIGN_IDENTITY" != "$identity" ]; then
    echo "Use RELEASE_IDENTITY for both builds or unset CODE_SIGN_IDENTITY." >&2
    exit 1
fi
if [ "$identity" = "-" ] || ! security find-identity -p codesigning | grep -Fq "\"$identity\""; then
    echo "Missing signing identity \"$identity\". Restore its certificate and private key." >&2
    echo "For a first-time source build, run sh Scripts/make-release-cert.sh." >&2
    exit 1
fi

sign_tandem() {
    codesign --force --sign "$identity" --options runtime --timestamp=none "$1"
    codesign --verify --strict "$1"
}
