#!/usr/bin/env bash
# Render only. Never installs a unit, starts a manager, or handles credential bytes.
set -euo pipefail
export LC_ALL=C
[[ $# == 5 ]] || exit 2
role=$1
home=$2
generation=$3
uid=$4
gid=$5
[[ $home =~ ^(/[a-zA-Z0-9_.-]+)+$ && $home/ != */../* && $home/ != */./* &&
   $generation =~ ^[a-f0-9]{32}$ && $generation != 00000000000000000000000000000000 &&
   $uid =~ ^[1-9][0-9]{0,8}$ && $gid =~ ^[1-9][0-9]{0,8}$ ]] || exit 2
project=$home/workspace/m-pc
credential_root=/run/muse-m-pc-$generation
case $role in
  app)
    printf '%s\n' '[Unit]' 'Description=Muse m-pc authenticated MCP origin' "Requires=muse-m-pc-connector-$generation.service" "After=muse-m-pc-connector-$generation.service" '' '[Service]' \
      'Type=exec' "User=$uid" "Group=$gid" "WorkingDirectory=$project" \
      "StateDirectory=muse-m-pc-app-$generation" 'StateDirectoryMode=0700' \
      "LoadCredential=m-pc-worker-upstream-key:$credential_root/m-pc-worker-upstream-key" \
      'NoNewPrivileges=yes' 'UMask=0077' 'PrivateTmp=yes' 'ProtectSystem=strict' \
      'CapabilityBoundingSet=' 'KillMode=control-group' 'Restart=on-failure' 'RestartSec=5s'
    # systemd must pass a literal dollar sign to Bash. Do not pass keys in argv.
    # The proxy uses its official env option; its stdio child gets an empty environment.
    loader='set +x; if ! IFS= read -r MCP_PROXY_API_KEY < "$$1" && [[ -z "$$MCP_PROXY_API_KEY" ]]; then exit 78; fi; [[ -n "$$MCP_PROXY_API_KEY" ]] || exit 78; HOME=$$2; export HOME MCP_PROXY_API_KEY; exec "$$3" "$$4" --host 127.0.0.1 --port 17866 --server stream --endpoint /mcp --no-modern --no-eventStore -- /usr/bin/env -i PATH=/usr/bin:/bin LC_ALL=C "HOME=$$2" "$$3" "$$5"'
    printf "ExecStart=/usr/bin/env -i PATH=/usr/bin:/bin LC_ALL=C /usr/bin/bash -c '%s' muse-app %%d/m-pc-worker-upstream-key %%S/muse-m-pc-app-%s /usr/bin/node %s/node_modules/mcp-proxy.dist/bin/mcp-proxy.mjs %s/vendor/desktop/dist/index.js\n" \
      "$loader" "$generation" "$project" "$project"
    ;;
  connector)
    # The connector binary in a reviewed runtime release is supplied separately.
    # A dynamically allocated UID prevents sharing the app user's credential access.
    # --edge selects TCP destinations. The pinned HTTP/2 client sends
    # h2.cftunnel.com by default, independently of those names. See
    # test-cloudflared-sni.sh and EGRESS-ENVIRONMENT.md.
    printf '%s\n' '[Unit]' 'Description=Muse m-pc Cloudflare Connector' 'After=network.target' "PartOf=muse-m-pc-app-$generation.service" 'StopWhenUnneeded=yes' '' '[Service]' \
      'Type=exec' 'DynamicUser=yes' 'NoNewPrivileges=yes' 'UMask=0077' 'ProtectSystem=strict' \
      'CapabilityBoundingSet=' 'KillMode=control-group' 'Restart=on-failure' 'RestartSec=5s' \
      "LoadCredential=m-pc-connector-token:$credential_root/m-pc-connector-token" \
      "BindReadOnlyPaths=$credential_root/cloudflared:/run/muse-m-pc-connector-image-$generation" \
      "ExecStart=/usr/bin/env -i PATH=/usr/bin:/bin LC_ALL=C /run/muse-m-pc-connector-image-$generation --no-autoupdate tunnel --protocol http2 --edge-ip-version 4 --edge region1.v2.argotunnel.com:7844 --edge region2.v2.argotunnel.com:7844 --no-prechecks --metrics 127.0.0.1:20241 run --token-file %d/m-pc-connector-token"
    ;;
  *) exit 2 ;;
esac
