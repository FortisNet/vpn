# Sourced by build and test scripts: selects OpenSSL 3 for headers, libraries and
# the command line tool. The app ships OpenSSL 3.5, and Homebrew's default can be 4,
# which deprecates calls used here. OPENSSL_PREFIX selects another OpenSSL 3 copy.
if test -z "${OPENSSL_PREFIX:-}" && test "$(uname -s)" = Darwin; then
  for formula in openssl@3.5 openssl@3; do
    OPENSSL_PREFIX=$(brew --prefix --installed "$formula" 2>/dev/null) && break
  done
fi
if test -n "${OPENSSL_PREFIX:-}"; then
  if ! test -x "$OPENSSL_PREFIX/bin/openssl"; then
    echo "No OpenSSL in $OPENSSL_PREFIX" >&2
    exit 1
  fi
  export PKG_CONFIG_PATH="$OPENSSL_PREFIX/lib/pkgconfig${PKG_CONFIG_PATH:+:$PKG_CONFIG_PATH}"
  export PATH="$OPENSSL_PREFIX/bin:$PATH"
fi
case "$(pkg-config --modversion openssl 2>/dev/null) $(openssl version 2>/dev/null)" in
  3.*" OpenSSL 3."*) ;;
  *) echo 'OpenSSL 3 is required. On macOS: brew install openssl@3.5' >&2; exit 1 ;;
esac
