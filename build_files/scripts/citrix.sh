#!/bin/bash

set -ouex pipefail

SCRIPTDIR="$(dirname "$(realpath "$0")")"
# shellcheck source=dnf.sh
source "${SCRIPTDIR}/dnf.sh"

# Oldest Citrix Workspace app release this script supports. Releases older than
# this are rejected; newer upstream releases are fine, so this is a floor and
# not an exact match.
readonly CITRIX_MIN_VERSION="26.08.0.225"

# The download page publishes every artifact with its own SHA-256 checksum. The
# link carries a short lived __gda__ token, so the page has to be fetched in the
# same run that downloads the artifact.
readonly CITRIX_DOWNLOAD_PAGE="https://www.citrix.com/downloads/workspace-app/linux/workspace-app-for-linux-latest.html"

# The tarball keeps the client payload in linuxx64/linuxx64.cor/, which is the
# layout the RHEL RPM used to install under /opt/Citrix/ICAClient/.
readonly CITRIX_INSTALL_DIR="/opt/Citrix/ICAClient"

# Runtime dependencies of the tarball payload. The tarball bundles its own
# libcef, libffmpeg, libavcodec, libavutil and libopencv, so no multimedia or
# computer vision packages are needed for those, but the GStreamer 1.0 plugins
# and VA-API support used by the client still are.
#
# mesa, libdrm and the libglvnd stack are deliberately absent: dnf5_guarded
# excludes them to protect Bazzite's graphics stack and naming an excluded
# package is a hard error for dnf5. They are expected to be resolved against
# the already installed copies in the desktop base image, which is why the
# dependency set below must not be weakened with --skip-broken or
# --skip-unavailable: those would silently drop webkit2gtk4.1,
# gstreamer1-plugins-base and libva from the transaction.
#
# tar and gzip are not runtime dependencies of the client, they are needed to
# unpack the tarball this script installs.
readonly CITRIX_DEPS=(
    alsa-lib
    at-spi2-atk
    at-spi2-core
    atk
    cairo
    cups-libs
    dbus-libs
    expat
    fuse3
    gdk-pixbuf2
    glib2
    gstreamer1
    gstreamer1-plugins-base
    gtk3
    heimdal-libs
    javascriptcoregtk4.1
    krb5-libs
    libX11
    libXaw
    libXcomposite
    libXdamage
    libXext
    libXfixes
    libXi
    libXinerama
    libXmu
    libXrandr
    libXrender
    libXt
    libcurl
    libinput
    libogg
    libpng
    libsecret
    libsoup3
    libuuid
    libva
    libvorbis
    libxcb
    libxkbcommon
    nspr
    nss
    nss-util
    pango
    pcsc-lite-libs
    pulseaudio-libs
    sane-backends-libs
    speex
    sqlite-libs
    systemd-libs
    webkit2gtk4.1
    zlib-ng-compat
    # Needed to unpack the tarball this script installs from.
    gzip
    tar
)

# Writes the desktop entries for the client programs. The upstream installer
# generates these itself and the RHEL RPM generated the same ones, so they are
# reproduced here the same way: one entry per program, with the entries for the
# file type and scheme handlers hidden from the launcher.
#
# $1 program, $2 name, $3 startup wm class, $4 mime type.
write_desktop_entry() {
    local program="${1}"
    local name="${2}"
    local wm_class="${3}"
    local mime_type="${4}"
    local icon
    local try_exec
    local exec_line=""

    case "${program}" in
        selfservice)
            icon="receiver.png"
            try_exec="${CITRIX_INSTALL_DIR}/selfservice"
            exec_line="${CITRIX_INSTALL_DIR}/selfservice --icaroot ${CITRIX_INSTALL_DIR} %s"
            ;;
        wfica)
            icon="receiver.png"
            try_exec="${CITRIX_INSTALL_DIR}/wfica"
            exec_line="${CITRIX_INSTALL_DIR}/adapter -icaroot ${CITRIX_INSTALL_DIR} %f"
            ;;
        receiver | receiver_fido2 | fido2_llt | ctxaadsso | citrixweb)
            icon="receiver.png"
            try_exec="${CITRIX_INSTALL_DIR}/util/ctxwebhelper"
            exec_line="${CITRIX_INSTALL_DIR}/util/ctxwebhelper %u"
            ;;
        citrixapp)
            icon="receiver.png"
            try_exec="${CITRIX_INSTALL_DIR}/selfservice"
            exec_line="${CITRIX_INSTALL_DIR}/selfservice %u"
            ;;
        logmgr | sendfeedback | nfcui)
            icon="utility.png"
            try_exec="${CITRIX_INSTALL_DIR}/util/${program}"
            ;;
        new_store)
            icon="utility.png"
            try_exec="${CITRIX_INSTALL_DIR}/util/new_store"
            exec_line="${CITRIX_INSTALL_DIR}/util/new_store -icaroot ${CITRIX_INSTALL_DIR} %f"
            ;;
        *)
            icon="utility.png"
            try_exec="${CITRIX_INSTALL_DIR}/util/${program}"
            exec_line="${CITRIX_INSTALL_DIR}/util/${program} -icaroot ${CITRIX_INSTALL_DIR}"
            ;;
    esac

    {
        echo '[Desktop Entry]'
        echo 'Encoding=UTF-8'
        echo 'Version=1.0'
        echo 'Type=Application'
        echo "Name=${name}"
        if [[ -n "${wm_class}" ]]; then
            echo "StartupWMClass=${wm_class}"
        fi
        # Only the self service entry is shown in the launcher, the others are
        # handlers that are reached through their file type or scheme.
        if [[ "${program}" != "selfservice" ]]; then
            echo 'NoDisplay=true'
        fi
        if [[ -n "${mime_type}" ]]; then
            echo "MimeType=${mime_type}"
        fi
        echo 'Categories=Application;Network;X-Red-Hat-Base;X-SuSE-Core-Internet;'
        echo "Icon=${CITRIX_INSTALL_DIR}/icons/${icon}"
        echo "TryExec=${try_exec}"
        if [[ -n "${exec_line}" ]]; then
            echo "Exec=${exec_line}"
        fi
    } >"${CITRIX_INSTALL_DIR}/desktop/${program}.desktop"
}

# Writes all of the desktop entries the upstream installer creates.
write_desktop_entries() {
    write_desktop_entry "selfservice" "Citrix Workspace" "" ""
    write_desktop_entry "wfica" "Citrix Workspace Engine" "Wfica" "application/x-ica;"
    write_desktop_entry "new_store" "Add Citrix Store" "" "application/vnd.citrix.receiver.configure;"
    write_desktop_entry "configmgr" "Citrix Workspace (configmgr)" "" ""
    write_desktop_entry "conncenter" "Citrix Workspace (conncenter)" "" ""
    write_desktop_entry "receiver" "Citrix Workspace Launcher" "Wfica" "x-scheme-handler/receiver"
    write_desktop_entry "receiver_fido2" "Citrix Workspace Launcher" "Wfica" "x-scheme-handler/citrixauthwebviewdone"
    write_desktop_entry "fido2_llt" "Citrix Workspace Launcher" "Wfica" "x-scheme-handler/ctxlinuxamloauth"
    write_desktop_entry "logmgr" "Citrix Workspace (logmgr)" "" ""
    write_desktop_entry "sendfeedback" "Citrix Workspace (sendfeedback)" "" ""
    write_desktop_entry "nfcui" "Citrix Workspace (nfcui)" "" ""
    write_desktop_entry "citrixapp" "Citrix Workspace Launcher" "Wfica" "x-scheme-handler/citrixapp"
    write_desktop_entry "ctxaadsso" "Citrix Workspace Launcher" "Wfica" "x-scheme-handler/ctxaadsso"
    write_desktop_entry "citrixweb" "Citrix Workspace Launcher" "Wfica" "x-scheme-handler/citrixweb"
}

# Applies the manifest that the tarball ships for its payload. The manifest
# describes the directories, the files, their modes and the links, so the links
# and the modes are recreated from it. A plain extraction of the archive only
# provides the files.
#
# $1 path of the tarball, $2 path the manifest is written to.
apply_manifest() {
    local tarball="${1}"
    local manifest="${2}"
    local psf_type
    local psf_name
    local psf_second
    local psf_third
    local psf_parent

    tar -xzf "${tarball}" -C "$(dirname "${manifest}")" --strip-components=2 ./linuxx64/linuxx64.psf

    # A link line is "s <name> <target> <package> <mode> ..." while a file or
    # a directory line is "<type> <name> <package> <mode> ...", so the fields
    # after the name have to be picked per record type.
    while read -r psf_type psf_name psf_second psf_third _; do
        case "${psf_type}" in
            s)
                # The link target is relative to the directory holding the link.
                psf_parent="$(dirname "${psf_name}")"
                [[ -e "${CITRIX_INSTALL_DIR}/${psf_parent}/${psf_second}" ]] || continue
                ln -sfn "${psf_second}" "${CITRIX_INSTALL_DIR}/${psf_name}"
                ;;
            d)
                # The upstream installer makes the directories writable for the
                # owner after applying the mode from the manifest.
                [[ -e "${CITRIX_INSTALL_DIR}/${psf_name}" ]] || continue
                chmod "${psf_third}" "${CITRIX_INSTALL_DIR}/${psf_name}"
                chmod u+w "${CITRIX_INSTALL_DIR}/${psf_name}"
                ;;
            f)
                [[ -e "${CITRIX_INSTALL_DIR}/${psf_name}" ]] || continue
                chmod "${psf_third}" "${CITRIX_INSTALL_DIR}/${psf_name}"
                ;;
        esac
    done <"${manifest}"

    rm -f "${manifest}"
}

if [[ "${BUILD_CITRIX:-0}" == "1" ]]; then
    PAGE_FILE="/tmp/citrix_workspace_latest.html"
    DL_TARGET="/tmp/citrix_workspace_x86_64.tar.gz"
    PSF_FILE="/tmp/linuxx64.psf"
    # Set while /opt points at the factory directory instead of /var/opt.
    OPT_REPOINTED=0

    cleanup() {
        local rc=$?
        # The trap must not fail, a failure here would skip the restore of
        # /opt and would hide the reason the build failed.
        set +e
        rm -f "${PAGE_FILE}" "${DL_TARGET}" "${PSF_FILE}"
        if [[ "${OPT_REPOINTED}" == "1" ]]; then
            rm -f /opt
            ln -sfn /var/opt /opt
        fi
        return "${rc}"
    }
    # The page and the tarball are large, so drop them even when a step fails.
    trap cleanup EXIT

    # The dependencies are needed in both modes, the client cannot run without them.
    dnf5_guarded install -y "${CITRIX_DEPS[@]}"

    if [[ "${BUILD_CITRIX_DEPS_ONLY:-0}" != "1" ]]; then
        wget --no-hsts -O "${PAGE_FILE}" "${CITRIX_DOWNLOAD_PAGE}"

        # Every artifact sits in its own <div class="downloadComponent section">
        # block that holds both the download link and the published checksum.
        # The link and the checksum have to be taken from the same block, and
        # the x86_64 tarball has to be picked over the ARM one, so the page is
        # parsed block by block instead of line by line.
        mapfile -t CITRIX_ARTIFACTS < <(
            awk -v RS='<div class="downloadComponent section">' '
                {
                    if (match($0, /rel="[^"]*linuxx64-[^"]*\.tar\.gz\?__[^"]*"/)) {
                        url = substr($0, RSTART + 5, RLENGTH - 6)
                        if (match($0, /SHA-256 - [0-9a-fA-F]+/)) {
                            sha = substr($0, RSTART + 10, RLENGTH - 10)
                            print url "\t" sha
                        }
                    }
                }
            ' "${PAGE_FILE}"
        )

        if [[ "${#CITRIX_ARTIFACTS[@]}" -ne 1 ]]; then
            # An artifact that is listed without a parsable checksum is dropped
            # by the parser, so the page is searched for it to tell the two
            # cases apart.
            if grep -qE 'rel="[^"]*linuxx64-[^"]*\.tar\.gz\?__[^"]*"' "${PAGE_FILE}"; then
                echo "Unable to parse the SHA-256 checksum of the linuxx64 tarball on ${CITRIX_DOWNLOAD_PAGE}"
            else
                echo "Expected exactly one linuxx64 tarball on ${CITRIX_DOWNLOAD_PAGE}, found ${#CITRIX_ARTIFACTS[@]}"
            fi
            exit 1
        fi

        IFS=$'\t' read -r CITRIX_REL_URL CITRIX_CHECKSUM <<<"${CITRIX_ARTIFACTS[0]}"

        if [[ -z "${CITRIX_REL_URL}" || -z "${CITRIX_CHECKSUM}" ]]; then
            echo "Unable to parse the tarball URL and SHA-256 checksum from ${CITRIX_DOWNLOAD_PAGE}"
            exit 1
        fi

        # The checksum is compared in lower case, the page could publish it in
        # either case.
        CITRIX_CHECKSUM="${CITRIX_CHECKSUM,,}"

        if [[ ! "${CITRIX_CHECKSUM}" =~ ^[0-9a-f]{64}$ ]]; then
            echo "Parsed SHA-256 checksum is malformed: ${CITRIX_CHECKSUM}"
            exit 1
        fi

        # The version is part of the file name, the query string carries only
        # the short lived download token.
        CITRIX_FILENAME="${CITRIX_REL_URL%%\?*}"
        CITRIX_FILENAME="${CITRIX_FILENAME##*/}"
        if [[ "${CITRIX_FILENAME}" =~ ^linuxx64-([0-9]+(\.[0-9]+)*)(-[0-9]+)?\.tar\.gz$ ]]; then
            CITRIX_VERSION="${BASH_REMATCH[1]}"
        else
            echo "Unable to extract Citrix version from ${CITRIX_FILENAME}"
            exit 1
        fi

        # sort -V puts the older release first, so the download is recent
        # enough when the floor is the lower of the two versions.
        if [[ "$(printf '%s\n%s\n' "${CITRIX_MIN_VERSION}" "${CITRIX_VERSION}" | sort -V | head -n 1)" != "${CITRIX_MIN_VERSION}" ]]; then
            echo "Citrix Workspace app ${CITRIX_VERSION} is older than the required minimum ${CITRIX_MIN_VERSION}"
            exit 1
        fi

        # The link is protocol relative on the download page.
        CITRIX_URL="https:${CITRIX_REL_URL}"
        wget --no-hsts "${CITRIX_URL}" -O "${DL_TARGET}"

        DL_CHECKSUM="$(sha256sum "${DL_TARGET}" | awk '{print $1}')"
        if [[ "${CITRIX_CHECKSUM}" != "${DL_CHECKSUM}" ]]; then
            echo "Checksum does not match!"
            echo "Expected: ${CITRIX_CHECKSUM}, Found: ${DL_CHECKSUM}"
            echo "Expected version: ${CITRIX_VERSION}"
            exit 1
        fi

        # The base image has /opt as a symlink to /var/opt, which is wiped when
        # the image is deployed. The payload is therefore installed into the
        # factory directory, from where the base image's tmpfiles rule copies
        # it to /var/opt on first boot.
        #
        # The flag is set before /opt is touched, so that the trap restores it
        # even when one of the steps below fails.
        OPT_REPOINTED=1
        rm -f /opt
        mkdir -p /usr/share/factory/opt
        ln -s /usr/share/factory/opt /opt # See: https://github.com/ublue-os/image-template/pull/100

        mkdir -p "${CITRIX_INSTALL_DIR}"
        # The archive members are stored with a leading "./", which counts as a
        # path component, so three components are stripped to reproduce the
        # /opt/Citrix/ICAClient/ layout of the RPM.
        tar -xzf "${DL_TARGET}" -C "${CITRIX_INSTALL_DIR}" --strip-components=3 ./linuxx64/linuxx64.cor

        # Check that the payload was laid out as expected, a wrong number of
        # stripped components would silently produce a broken install.
        for CITRIX_REQUIRED in \
            "wfica" \
            "selfservice" \
            "adapter" \
            "util/new_store" \
            "util/ctxwebhelper" \
            "icons/receiver.png" \
            "icons/000_Receiver_64.png" \
            "desktop/Citrix-mime_types.xml" \
            "nls/en/module.ini" \
            "nls/en/index.htm"; do
            if [[ ! -e "${CITRIX_INSTALL_DIR}/${CITRIX_REQUIRED}" ]]; then
                echo "Citrix Workspace app ${CITRIX_VERSION} was not installed correctly, ${CITRIX_REQUIRED} is missing"
                exit 1
            fi
        done

        # The upstream installer links the locale specific files into place,
        # the client reads them from these locations.
        ln -sfn nls/en.UTF-8/eula.txt "${CITRIX_INSTALL_DIR}/eula.txt"
        ln -sfn ../nls/en/module.ini "${CITRIX_INSTALL_DIR}/config/module.ini"
        ln -sfn ../nls/en/wfclient.template "${CITRIX_INSTALL_DIR}/config/wfclient.template"
        ln -sfn ../nls/en/appsrv.template "${CITRIX_INSTALL_DIR}/config/appsrv.template"
        ln -sfn ../nls/en/index.htm "${CITRIX_INSTALL_DIR}/help/index.htm"

        # The upstream installer marks the installation as a server one, which
        # keeps the per user configuration files of the clients apart.
        touch "${CITRIX_INSTALL_DIR}/config/.server"
        chmod 444 "${CITRIX_INSTALL_DIR}/config/.server"

        # The client is only useful if the desktop entries and the MIME types
        # point at it, the RHEL RPM did this in its postinstall scriptlet.
        mkdir -p /usr/share/applications /usr/share/mime/packages /etc/xdg

        # The tarball ships only the desktop entries of the scheme handlers, the
        # upstream installer generates all of them, so they are generated here
        # the same way and then published.
        write_desktop_entries
        for CITRIX_DESKTOP in \
            "selfservice" \
            "wfica" \
            "new_store" \
            "configmgr" \
            "conncenter" \
            "receiver" \
            "receiver_fido2" \
            "fido2_llt" \
            "logmgr" \
            "sendfeedback" \
            "nfcui" \
            "citrixapp" \
            "ctxaadsso" \
            "citrixweb"; do
            cp "${CITRIX_INSTALL_DIR}/desktop/${CITRIX_DESKTOP}.desktop" /usr/share/applications/
        done

        # The tarball ships the client files but not the links and the modes that
        # the RHEL RPM also carried. The manifest in the tarball describes
        # both, so they are recreated from it: the links are the locale aliases
        # such as nls/C and nls/en.utf8, the XCapture links and the hashed
        # certificate links in keystore/cacerts, and the modes are the ones the
        # upstream installer applies. Without the links the client cannot
        # resolve its locale files and the certificate store stays incomplete.
        #
        # This runs after the desktop entries are written because the manifest
        # makes them read only.
        apply_manifest "${DL_TARGET}" "${PSF_FILE}"

        # The bundled OpenCV libraries have a SONAME that no file in the
        # archive carries, so the loader cannot resolve them on its own. The
        # upstream installer creates the links for them, which is what makes
        # the background blur effect of the client work.
        if [[ -d "${CITRIX_INSTALL_DIR}/lib/third_party" ]]; then
            ldconfig -n "${CITRIX_INSTALL_DIR}/lib/third_party"
        fi

        # The client runs the GStreamer helper programs by their plain names,
        # the archive only carries the versioned ones. The upstream installer
        # links them to the version it supports.
        for CITRIX_GST_HELPER in gst_play gst_read; do
            if [[ -e "${CITRIX_INSTALL_DIR}/util/${CITRIX_GST_HELPER}1.0" ]]; then
                ln -sfn "${CITRIX_GST_HELPER}1.0" "${CITRIX_INSTALL_DIR}/util/${CITRIX_GST_HELPER}"
            fi
        done

        # The client ships a GStreamer plugin, GStreamer only finds plugins
        # that are linked into its plugin directories. The upstream installer
        # links them into the system directories as well.
        for CITRIX_GST_DIR in /usr/lib64/gstreamer-1.0 /usr/lib/x86_64-linux-gnu/gstreamer-1.0; do
            [[ -d "${CITRIX_GST_DIR}" ]] || continue
            if [[ -e "${CITRIX_INSTALL_DIR}/util/libgstflatstm1.0.so" ]]; then
                ln -sfn "${CITRIX_INSTALL_DIR}/util/libgstflatstm1.0.so" "${CITRIX_GST_DIR}/libgstflatstm.so"
            fi
            if [[ -e "${CITRIX_INSTALL_DIR}/lib/libctxbeffect.so" ]]; then
                ln -sfn "${CITRIX_INSTALL_DIR}/lib/libctxbeffect.so" "${CITRIX_GST_DIR}/libctxbeffect.so"
            fi
        done

        cp "${CITRIX_INSTALL_DIR}/desktop/Citrix-mime_types.xml" /usr/share/mime/packages/
        mkdir -p /usr/share/icons/hicolor/64x64/apps
        cp "${CITRIX_INSTALL_DIR}/icons/000_Receiver_64.png" /usr/share/icons/hicolor/64x64/apps/Citrix-Receiver.png

        # The defaults are the same ones the upstream installer registers, the
        # value of an entry is a semicolon separated list of desktop file IDs.
        # The file can already hold defaults of the base image, so the entries
        # are added to the default section instead of replacing the file.
        touch /etc/xdg/mimeapps.list
        while read -r CITRIX_MIME CITRIX_DESKTOP; do
            grep -qE "^${CITRIX_MIME}=" /etc/xdg/mimeapps.list && continue
            CITRIX_MIMEAPPS="$(awk -v entry="${CITRIX_MIME}=${CITRIX_DESKTOP};" '
                BEGIN { added = 0 }
                /^\[Default Applications\]$/ {
                    print
                    if (!added) { print entry; added = 1 }
                    next
                }
                { print }
                END {
                    if (!added) {
                        print "[Default Applications]"
                        print entry
                    }
                }
            ' /etc/xdg/mimeapps.list)"
            printf '%s\n' "${CITRIX_MIMEAPPS}" >/etc/xdg/mimeapps.list
        done <<'EOF'
application/x-ica wfica.desktop
application/vnd.citrix.receiver.configure new_store.desktop
x-scheme-handler/receiver receiver.desktop
x-scheme-handler/citrixauthwebviewdone receiver_fido2.desktop
x-scheme-handler/ctxlinuxamloauth fido2_llt.desktop
x-scheme-handler/citrixapp citrixapp.desktop
x-scheme-handler/ctxaadsso ctxaadsso.desktop
x-scheme-handler/citrixweb citrixweb.desktop
EOF

        if command -v update-mime-database >/dev/null 2>&1; then
            update-mime-database /usr/share/mime || true
        fi

        # The desktop entries and the icon are only picked up by the desktop
        # environment once the caches are rebuilt.
        if command -v update-desktop-database >/dev/null 2>&1; then
            update-desktop-database /usr/share/applications || true
        fi
        if command -v gtk-update-icon-cache >/dev/null 2>&1; then
            gtk-update-icon-cache -f -t /usr/share/icons/hicolor || true
        fi

        rm -f /opt
        ln -s /var/opt /opt
        OPT_REPOINTED=0
    fi
fi
