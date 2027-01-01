#!/bin/bash
# Installed only inside the matrix sandbox.
unit=${!#}
if [[ $0 == *systemd-run ]]; then
  case " $* " in
    *' --unit=muse-permissions-direct-'*) touch /tmp/permission-job ;;
    *' --unit=muse-permissions-exit-'*) [[ -f /tmp/selected ]] || touch /tmp/premature; touch /tmp/exit-job ;;
    *' --unit=muse-rust-'*)
      touch /tmp/rust-job
      tools=/home/hatch/workspace/mcp/tools/1.88.0/bin
      mkdir -p "$tools"
      ln -s /usr/bin/true "$tools/cargo"
      ln -s /usr/bin/true "$tools/rustc" || exit 1
      [[ $* == *"StandardOutput=truncate:${unit%/*}/rust.events"* ]] || exit 1
      printf 'rust_install_started\nrust_install_complete\n' >"${unit%/*}/rust.events" ;;
    *) exit 1 ;;
  esac
  exit
fi
case " $* " in
  *' show '*)
    load=not-found active=inactive sub=dead invocation=
    [[ ! -f /run/systemd/system/$unit ]] || load=loaded
    if [[ -f /tmp/$unit ]]; then
      active=active sub=running invocation=11111111111111111111111111111111
    fi
    if [[ $* == *FragmentPath* ]]; then
      printf 'LoadState=%s\nFragmentPath=/run/systemd/system/%s\nDropInPaths=\n' "$load" "$unit"
    elif [[ $* == *MainPID* ]]; then
      printf 'Id=%s\nActiveState=%s\nMainPID=111\nInvocationID=%s\n' "$unit" "$active" "$invocation"
    else
      printf 'Id=%s\nLoadState=%s\nActiveState=%s\nSubState=%s\nInvocationID=%s\n' "$unit" "$load" "$active" "$sub" "$invocation"
    fi ;;
  *' daemon-reload '*) : ;;
  *' stop '*) rm -f "/tmp/$unit" ;;
  *' start '*|*' restart '*|*' try-restart '*)
    if [[ $* == *' restart '* || $* == *' try-restart '* ]]; then
      echo "$unit" >>/tmp/restarted
      # Simulate systemd's BindsTo stop propagation to daemon and route.
      if [[ $unit == muse-m-pc-app-* ]]; then rm -f /tmp/muse-ts-*.service; fi
      rm -f /tmp/muse-{serve,funnel}-*.service
    fi
    touch "/tmp/$unit"
    if [[ $unit == muse-ts-* || $unit == muse-m-pc-app-* ]]; then
      if [[ -f /home/hatch/workspace/mcp/tools/no-exit ]]; then echo disabled; else echo ok; fi >"/tmp/$unit.proxy"
    fi ;;
  *) exit 1 ;;
esac
