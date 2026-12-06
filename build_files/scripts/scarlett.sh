#!/bin/bash

set -ouex pipefail

SCRIPTDIR="$(dirname "$(realpath "$0")")"
source "${SCRIPTDIR}/dnf.sh"

if [[ "${BUILD_SCARLETT:-0}" != "1" ]]; then
    exit 0
fi

# jq is only needed by the enabled feature. curl and rpm come with Bazzite.
if ! command -v jq >/dev/null; then
    dnf5_guarded install -y jq
fi

ARCH="$(rpm --eval '%{_arch}')"
FEDORA="$(rpm --eval '%{fedora}')"
DOWNLOAD_DIR="$(mktemp -d)"
trap 'rm -rf -- "${DOWNLOAD_DIR}"' EXIT

fetch() {
    curl --fail --silent --show-error --location \
        --retry 3 --connect-timeout 20 --max-time 180 \
        --proto '=https' --proto-redir '=https' "$@"
}

verify_rpm() {
    local rpm_file="$1" package="$2" asset_name="$3"
    local verify_output verify_line element element_norm status bad_detail=""
    local parsed=0 digest_bad=0 header_sha256_ok=0 payload_sha256_ok=0
    local signature_seen=0 signature_bad=0
    local -a element_words

    # Internal header and payload digests must verify. Signatures are not
    # required: unsigned upstream RPMs are accepted on digests plus the
    # mandatory upstream checksum.
    if ! rpmkeys --checksig --nosignature "${rpm_file}"; then
        echo "Scarlett: ${package} asset ${asset_name} failed rpm digest verification" >&2
        return 1
    fi

    # Classify verbose results by element name and status only; wording
    # varies between rpm versions. NOTFOUND marks an absent element (e.g. no
    # signature of that type), not a failed check, except that the required
    # Header SHA256 digest and Payload SHA256 digest elements must be OK.
    verify_output="$(rpmkeys --checksig --verbose "${rpm_file}" 2>&1 || true)"
    while IFS= read -r verify_line; do
        if [[ "${verify_line}" =~ ^[[:space:]]+(.+):[[:space:]]+(NOTTRUSTED|NOTFOUND|UNKNOWN|NOKEY|BAD|OK)([^A-Za-z]|$) ]]; then
            parsed=$((parsed + 1))
            element="${BASH_REMATCH[1]}"
            status="${BASH_REMATCH[2]}"
            read -r -a element_words <<< "${element}"
            element_norm="${element_words[*],,}"
            case "${element_norm}" in
                *digest*)
                    case "${status}" in
                        BAD|NOKEY|NOTTRUSTED|UNKNOWN)
                            digest_bad=1
                            bad_detail="${element}: ${status}"
                            ;;
                    esac
                    if [[ "${element_norm}" == "header sha256 digest" && "${status}" == "OK" ]]; then
                        header_sha256_ok=1
                    fi
                    if [[ "${element_norm}" == "payload sha256 digest" && "${status}" == "OK" ]]; then
                        payload_sha256_ok=1
                    fi
                    ;;
                *signature*)
                    if [[ "${status}" != "NOTFOUND" ]]; then
                        signature_seen=1
                        if [[ "${status}" != "OK" ]]; then
                            signature_bad=1
                            bad_detail="${element}: ${status}"
                        fi
                    fi
                    ;;
            esac
        elif [[ "${verify_line}" =~ ^[[:space:]]+.*:[[:space:]]+[^[:space:]] ]]; then
            echo "Scarlett: ${package} asset ${asset_name} has unexpected rpm verification output (${verify_line})" >&2
            return 1
        fi
    done <<< "${verify_output}"

    if [[ "${parsed}" -eq 0 ]]; then
        echo "Scarlett: could not parse rpm verification output for ${package} asset ${asset_name}" >&2
        return 1
    fi
    if [[ "${digest_bad}" -eq 1 ]]; then
        echo "Scarlett: ${package} asset ${asset_name} failed rpm digest verification (${bad_detail})" >&2
        return 1
    fi
    if [[ "${header_sha256_ok}" -ne 1 || "${payload_sha256_ok}" -ne 1 ]]; then
        echo "Scarlett: ${package} asset ${asset_name} failed rpm digest verification (Header SHA256 digest and Payload SHA256 digest must be OK)" >&2
        return 1
    fi
    if [[ "${signature_bad}" -eq 1 ]]; then
        echo "Scarlett: ${package} asset ${asset_name} signature not OK (${bad_detail})" >&2
        return 1
    fi
    if [[ "${signature_seen}" -eq 1 ]]; then
        echo "Scarlett: ${asset_name} signature verified OK"
    else
        echo "Scarlett: ${asset_name} is unsigned; accepted on digest verification"
    fi
}

verify_firmware_rpm() {
    local rpm_file="$1" asset_name="$2"
    local rpm_paths rpm_reqs rpm_scripts rpm_triggers rpm_filetriggers
    local rpm_path rpm_req firmware_seen=0

    # Fallback packages must contain only firmware blobs and their license.
    if ! rpm_paths="$(rpm -qpl "${rpm_file}" 2>/dev/null)"; then
        echo "Scarlett: firmware fallback ${asset_name} failed rpm file listing" >&2
        return 1
    fi
    if ! rpm_scripts="$(rpm -qp --scripts "${rpm_file}" 2>/dev/null)"; then
        echo "Scarlett: firmware fallback ${asset_name} failed rpm scriptlets query" >&2
        return 1
    fi
    if ! rpm_triggers="$(rpm -qp --triggers "${rpm_file}" 2>/dev/null)"; then
        echo "Scarlett: firmware fallback ${asset_name} failed rpm triggers query" >&2
        return 1
    fi
    if ! rpm_filetriggers="$(rpm -qp --filetriggers "${rpm_file}" 2>/dev/null)"; then
        echo "Scarlett: firmware fallback ${asset_name} failed rpm file triggers query" >&2
        return 1
    fi
    if ! rpm_reqs="$(rpm -qp --requires "${rpm_file}" 2>/dev/null)"; then
        echo "Scarlett: firmware fallback ${asset_name} failed rpm requirements query" >&2
        return 1
    fi

    if [[ -n "${rpm_scripts//[[:space:]]/}" ]]; then
        echo "Scarlett: firmware fallback ${asset_name} has install scriptlets" >&2
        return 1
    fi
    if [[ -n "${rpm_triggers//[[:space:]]/}" ]]; then
        echo "Scarlett: firmware fallback ${asset_name} has triggers" >&2
        return 1
    fi
    if [[ -n "${rpm_filetriggers//[[:space:]]/}" ]]; then
        echo "Scarlett: firmware fallback ${asset_name} has file triggers" >&2
        return 1
    fi

    if [[ -z "${rpm_paths//[[:space:]]/}" ]]; then
        echo "Scarlett: firmware fallback ${asset_name} ships no files" >&2
        return 1
    fi
    while IFS= read -r rpm_path; do
        case "${rpm_path}" in
            /usr/lib/firmware/scarlett4|/usr/lib/firmware/scarlett4/*) ;;
            /usr/share/licenses/scarlett4-firmware|/usr/share/licenses/scarlett4-firmware/*) ;;
            *)
                echo "Scarlett: firmware fallback ${asset_name} ships ${rpm_path}" >&2
                return 1
                ;;
        esac
        case "${rpm_path}" in
            /usr/lib/firmware/scarlett4/?*)
                firmware_seen=1
                ;;
        esac
    done <<< "${rpm_paths}"
    if [[ "${firmware_seen}" -ne 1 ]]; then
        echo "Scarlett: firmware fallback ${asset_name} ships no files under /usr/lib/firmware/scarlett4/" >&2
        return 1
    fi

    if [[ -z "${rpm_reqs//[[:space:]]/}" ]]; then
        echo "Scarlett: firmware fallback ${asset_name} has no requirements" >&2
        return 1
    fi
    while IFS= read -r rpm_req; do
        if [[ -n "${rpm_req}" && "${rpm_req}" != "rpmlib("* ]]; then
            echo "Scarlett: firmware fallback ${asset_name} requires ${rpm_req}" >&2
            return 1
        fi
    done <<< "${rpm_reqs}"
}

download_rpm() {
    local package="$1" allow_prerelease="$2"
    local page=1 page_file release_file asset_file asset_name url digest checksum_file
    local rpm_file rpm_name rpm_arch rpm_release
    local candidates_file rpm_fallback=0 fallback_fedora

    # Read all pages: a stable release may be behind many newer prereleases.
    while :; do
        page_file="${DOWNLOAD_DIR}/${package}-page-${page}.json"
        fetch "https://api.github.com/repos/geoffreybennett/${package}/releases?per_page=100&page=${page}" \
            -o "${page_file}"
        jq -e 'type == "array"' "${page_file}" >/dev/null
        if [[ "$(jq 'length' "${page_file}")" -lt 100 ]]; then
            break
        fi
        page=$((page + 1))
    done

    release_file="${DOWNLOAD_DIR}/${package}-release.json"
    # GitHub's prerelease flag is authoritative, even for beta-named GUI tags.
    # FCP currently has no stable release; only that project gets an exception.
    jq -se --argjson allow_prerelease "${allow_prerelease}" '
        add | map(select(.draft == false)) |
        . as $releases | map(select(.prerelease == false)) |
        if length > 0 then max_by([.published_at, .id])
        elif $allow_prerelease and ($releases | length > 0)
        then $releases | max_by([.published_at, .id])
        else error("No eligible published release") end
    ' "${DOWNLOAD_DIR}/${package}"-page-*.json > "${release_file}"

    jq -r '"Scarlett release: \(.html_url) (prerelease=\(.prerelease))"' "${release_file}"
    asset_file="${DOWNLOAD_DIR}/${package}-asset.json"
    candidates_file="${DOWNLOAD_DIR}/${package}-candidates.json"
    # Require one binary RPM for this architecture (or noarch), built for this
    # Fedora release or without a Fedora suffix. Never search older releases.
    jq -e --arg package "${package}" --arg arch "${ARCH}" --arg fedora "${FEDORA}" '
        [.assets[] | select(.state == "uploaded") |
            select(.name | test("^" + $package + "-[0-9][A-Za-z0-9._+~%-]*\\.(" + $arch + "|noarch)\\.rpm$")) |
            select((.name | test("\\.fc[0-9]+\\." ) | not) or
                (.name | contains(".fc" + $fedora + ".")))]
    ' "${release_file}" > "${candidates_file}"
    # scarlett4-firmware ships release-independent firmware data: only when
    # nothing matches above may a noarch RPM built for another Fedora release
    # be used, and only after verify_firmware_rpm accepts its payload.
    if [[ "${package}" == "scarlett4-firmware" ]] &&
        [[ "$(jq 'length' "${candidates_file}")" -eq 0 ]]; then
        rpm_fallback=1
        jq -e --arg package "${package}" --arg fedora "${FEDORA}" '
            [.assets[] | select(.state == "uploaded") |
                select(.name | test("^" + $package + "-[0-9][A-Za-z0-9._+~%-]*\\.noarch\\.rpm$")) |
                select(.name | test("\\.fc[0-9]+\\.")) |
                select((.name | contains(".fc" + $fedora + ".")) | not)]
        ' "${release_file}" > "${candidates_file}"
    fi
    jq -e 'if length == 1 then .[0]
        else error("Expected exactly one compatible RPM in selected release") end
    ' "${candidates_file}" > "${asset_file}"

    asset_name="$(jq -er '.name' "${asset_file}")"
    url="$(jq -er '.browser_download_url' "${asset_file}")"
    # Restrict release assets to the official project, including checksums.
    [[ "${url}" == "https://github.com/geoffreybennett/${package}/releases/download/"* ]]
    rpm_file="${DOWNLOAD_DIR}/${asset_name}"
    echo "Scarlett RPM: ${url}"
    fetch "${url}" -o "${rpm_file}"

    digest="$(jq -r '.digest // empty' "${asset_file}")"
    if [[ -z "${digest}" ]]; then
        # Older release assets may lack API digests; use a release checksum
        # file if one exists. Match only the selected RPM's entry below.
        checksum_file="${DOWNLOAD_DIR}/${package}-checksums.txt"
        url="$(jq -er --arg name "${asset_name}" '
            [.assets[] | select(.state == "uploaded") |
                select(.name == ($name + ".sha256") or .name == "SHA256SUMS" or
                    .name == "SHA256SUMS.txt" or .name == "checksums.sha256")] |
            if length == 0 then "none"
            elif length == 1 then .[0].browser_download_url
            else error("Ambiguous release checksum files") end
        ' "${release_file}")"
        if [[ "${url}" != "none" ]]; then
            [[ "${url}" == "https://github.com/geoffreybennett/${package}/releases/download/"* ]]
            fetch "${url}" -o "${checksum_file}"
            digest="$(jq -Rrse --arg name "${asset_name}" '
                [split("\n")[] | scan("^([A-Fa-f0-9]{64}) [ *](.+)$") |
                    select(.[1] == $name or .[1] == ("./" + $name)) | .[0]] |
                if length == 1 then "sha256:" + .[0]
                else error("Missing or ambiguous RPM checksum") end
            ' "${checksum_file}")"
        fi
    fi
    if [[ -n "${digest}" ]]; then
        [[ "${digest}" =~ ^sha256:[A-Fa-f0-9]{64}$ ]]
        printf '%s  %s\n' "${digest#sha256:}" "${rpm_file}" | sha256sum --check --strict
    else
        echo "Scarlett: no upstream SHA-256 checksum for ${package} asset ${asset_name}" >&2
        return 1
    fi
    verify_rpm "${rpm_file}" "${package}" "${asset_name}"

    rpm_name="$(rpm -qp --queryformat '%{NAME}' "${rpm_file}")"
    rpm_arch="$(rpm -qp --queryformat '%{ARCH}' "${rpm_file}")"
    rpm_release="$(rpm -qp --queryformat '%{RELEASE}' "${rpm_file}")"
    [[ "${rpm_name}" == "${package}" ]]
    [[ "${rpm_arch}" == "${ARCH}" || "${rpm_arch}" == "noarch" ]]
    # Upstream ships some RPMs under distro-neutral names even when built for
    # another Fedora release, so only enforce the header .fcNN when the asset
    # name declares one. The firmware fallback is exempt either way.
    if [[ "${rpm_fallback}" != "1" && "${asset_name}" =~ \.fc[0-9]+\. ]]; then
        [[ "${rpm_release}" =~ \.fc([0-9]+)($|\.) ]]
        [[ "${BASH_REMATCH[1]}" == "${FEDORA}" ]]
    fi
    if [[ "${rpm_fallback}" == "1" ]]; then
        fallback_fedora="unknown"
        if [[ "${rpm_release}" =~ \.fc([0-9]+)($|\.) ]]; then
            fallback_fedora="${BASH_REMATCH[1]}"
        fi
        echo "Scarlett firmware fallback: ${asset_name} built for Fedora ${fallback_fedora}"
        verify_firmware_rpm "${rpm_file}" "${asset_name}"
    fi
    rpm -qp --queryformat 'Scarlett selected package: %{NAME} %{EPOCHNUM}:%{VERSION}-%{RELEASE}.%{ARCH}\n' "${rpm_file}"
    RPMS+=("${rpm_file}")
}

RPMS=()
download_rpm fcp-support true
download_rpm scarlett4-firmware false
download_rpm alsa-scarlett-gui false

# One guarded transaction resolves dependencies without replacing Bazzite's
# kernel/graphics stack. Do not start services or flash firmware in the build.
# Package trust comes from verify_rpm, so dnf's local signature check is off.
dnf5_guarded install -y --setopt=localpkg_gpgcheck=0 "${RPMS[@]}"
rpm -q --queryformat 'Scarlett installed package: %{NAME} %{EPOCHNUM}:%{VERSION}-%{RELEASE}.%{ARCH}\n' \
    fcp-support scarlett4-firmware alsa-scarlett-gui
