# Underlay NX 方針

`seg6/underlay` に NixOS (aarch64-linux) のゲストを追加する。Arch Linux ARM のゲストは残し、マシンごとにどちらを使うか選べるようにする。
macOS 側（Swift アプリ、`underlayd`、libkrun / virglrenderer / KosmicKrisp のパッチ群）は原則そのまま使う。

## 1. 現状の Arch 依存箇所

| 箇所 | 内容 | NixOS での扱い |
|---|---|---|
| `guest/kernel/` | ALARM の linux-aarch64 config + `underlay.config` + パッチ 0001〜0005 (ALARM) / 0101〜0105 (Underlay) | 同じソース・パッチ・config を Nix でビルド（2.3） |
| `guest/underlay-agent/` | agent、systemd unit、initcpio フック、D-Bus policy | Nix パッケージ + NixOS モジュール。initcpio フックは対象外 |
| `guest/underlay-guest/` | Mesa/Zink 環境変数、modprobe、repart、logind/sleep、libinput quirks、getty、modules-load、firstboot、setup-desktop、sync-repo、mount-shares、デスクトップ初期設定、Chromium フラグ、install スクリプト | NixOS モジュールへ宣言的に移植（2.5） |
| `guest/image/` + `ImageBuild.swift` | 初回にビルダー VM で ALARM tarball を取得・検証し、pacman でインストール | NixOS 用ビルダーを別途用意（2.2） |
| `crates/underlay-agent` | FHS 固定パス、`env_clear()` 後の固定 `PATH`、`/etc` 直接書換（PAM）、外部コマンド依存、mkinitcpio 前提の暗号化 | 実行時判定で NixOS 分岐（2.4） |
| `.github/workflows/build.yml` | ALARM コンテナでゲストをビルド → macOS で bundle | Nix ジョブを追加（2.9） |
| ホストアプリ・配布スクリプト | 文言、Arch ロゴと配色、予約ユーザー名、アプリ名・保存先・キーチェーン名・一時ファイル名 | ディストリ別の出し分け + アプリ名分離（2.7, 2.8） |

## 2. 基本方針

### 2.1 リポジトリ構成と flake
- リポジトリ直下に `flake.nix`、NixOS 関連は `nix/` に置く。
  - `nix/kernel.nix` → `packages.aarch64-linux.linux-underlay`
  - `nix/agent.nix` → `packages.aarch64-linux.underlay-agent`（`$out/bin/mac-open` のシンボリックリンクを含む）
  - `nix/modules/` → `nixosModules.underlay-guest`（ゲスト設定一式）、`nixosModules.underlay-desktop`（デスクトップ選択）
  - `nix/image/` → NixOS 用ビルダー（initramfs とスクリプト）
  - `nixosConfigurations.{base,plasma,hyprland,gnome}`: 配布するシステム構成
- flake の input は nixpkgs（`nixos-26.11`）1系統のみ。
- カーネルと agent は、モジュールが受け取る `pkgs` ではなく **この flake 自身の `packages`** を参照する。ゲスト側の nixpkgs が何であっても、同梱キャッシュに入れたものと同じになる。
- ゲストの `/etc/nixos/flake.nix` は `inputs.underlay.url = "github:ria3100/underlay-nx"` とし、`inputs.nixpkgs.follows = "underlay/nixpkgs"` で nixpkgs を underlay 側に揃える。`/etc/nixos` は git 管理にせず、`path:` として扱う。
- Arch 用の `guest/` は残す。upstream 追従時の衝突を減らすため、既存ファイルへの変更は最小限・局所的にする。

### 2.2 ディスクイメージの作り方（Arch 版と同じく、初回起動時にビルダー VM で作る）
- アプリには完成イメージを入れない。Arch 版と同じく **ビルダー（カーネル + initramfs + スクリプト）を同梱し、初回に一時 VM でディスクを組み立てる**。結果は `base-nixos.img` として保持し、2台目以降は APFS クローンにする。アプリ同梱のマニフェストが `base-nixos.img` より新しければ（アプリを更新したら）、次のマシン作成時に作り直す。同じマニフェストからは同じシステムができるため、Arch 版の 30 日ごとの作り直しは行わない。
- ビルダーの initramfs は Nix で作り、通常の（動的リンクの）`pkgs.nix` とそのクロージャ、`sfdisk`・`mkfs`・CA 証明書などインストールに必要な道具を入れる。
- NixOS 用ビルダー (`nix/image/build-image.sh`) の処理:
  1. Arch 版と同じ GPT（ESP 512MiB + arm64 discoverable root `B921B045-…`, ext4）を `sfdisk` で作る。ファイルシステムのラベルは `ESP` / `root`
  2. アプリ同梱のマニフェスト `manifest.tar`（toplevel のストアパス、underlay flake のソースのストアパス、`flake.lock`、substituter と公開鍵を書いた `nix.conf`）を使う。ネットから新しいマニフェストは取得しない。cache.nixos.org に無いパスは同梱キャッシュにしか無く、同梱キャッシュはアプリと同じマニフェストのものだけを持つため
  3. `nix-store --realise <toplevel> --store /mnt --max-jobs 0` にマニフェストの substituter（`cache.nixos.org`）と、アプリ同梱のキャッシュ（`Resources/nixos/builder/cache/`、cache.nixos.org に無いパスのみ）を渡し、クロージャ全体を `/mnt/nix/store` に署名検証つきで取得する。`TMPDIR` はディスク上、`SSL_CERT_FILE` と `NIX_CONFIG`（`sandbox = false`、`build-users-group =`）を設定する。`--max-jobs 0` により、キャッシュに無いものがあればビルドせず失敗する
  4. `nixos-install` は使わず、システムのプロファイル（`system-1-link`）と GC ルートのリンク、`/etc/NIXOS` を作る。有効化は初回起動時の stage 2 が行う
  5. ブートローダはビルダー VM に UEFI が無いため、スクリプトで明示的に設置する。`systemd-bootaa64.efi` を `EFI/BOOT/BOOTAA64.EFI` と `EFI/systemd/` にコピーし、toplevel のエントリを書く（Arch 版と同じ手法）。初回の `nixos-rebuild` 以降は NixOS の systemd-boot 管理に任せる
  6. `/etc/nixos` に `flake.nix` と toplevel に対応する `flake.lock` を書き出し、underlay flake と nixpkgs のソースもストアに入れておく。ゲスト内の評価でネット取得やリビジョンずれが起きないようにする
- 進捗表示は Arch 版と同じ `underlay-image: ...` 形式。`ImageBuild.swift` の `stage()` に NixOS 用の文言を足す。

### 2.3 カーネル
- **upstream の Arch 版と同じカーネルを使う**: `guest/kernel/PKGBUILD` と同じソース（版数・sha256）、パッチ 0001〜0005 / 0101〜0105、config（`config` に `underlay.config` をマージしたもの）を、Nix の `linuxManualConfig` でビルドする。
  - upstream がカーネルを更新したら、その変更を取り込むだけで追従できる。パッチのリベースや config の二重管理が発生しない
  - 不要ドライバを切った config をそのまま使うので、ビルド時間とキャッシュ容量も Arch 版と同程度になる
  - NixOS が要求するカーネル機能（`system.requiredKernelConfig`）を満たしているかはフェーズ1aで確認し、足りない項目は NixOS 用の追加 config として `nix/` に置く
- **initrd**: systemd stage-1 initrd を使う。initramfs なしの起動は目標にしない。最適化はモジュールの絞り込みと `underlay-bench boot` での計測で行う。
- **カーネル引数**: `console=hvc0 quiet TERM=dumb`（Arch 版の起動待ち対策を踏襲）、`virtio_gpu.host_vblank=1 virtio_gpu.cursor_hotspot=0`（modprobe.d ではなく引数で渡し、組み込みでも initrd での早期ロードでも効くようにする）。
- **マウント監視のレート制限**: `SYSTEMD_DEFAULT_MOUNT_RATE_LIMIT_BURST=32` をカーネル引数で PID 1 の環境変数として渡す。既定（1 秒に 5 回）では、起動直後のサービスが credentials をマウント・アンマウントするだけで上限に達し、`/sysroot` と `/boot` のマウントがそれぞれ 1 秒の区切りまで待たされるため（起動 3.7 秒のうち 1.7 秒）。
- **初回はゲスト内でカーネルをビルドさせない**: カーネルと agent はアプリ同梱のキャッシュから入れる（2.10）。その後の更新でカーネルや agent が変わった場合は、ゲスト内でビルドする。

### 2.4 underlay-agent の NixOS 対応
1つのバイナリで Arch と NixOS の両方に対応する（`/etc/NIXOS` の有無で判定）。変更は upstream にも出せる形にする。
- **自身のパス**: `prefs.rs`（`timeout` 経由）、`sessions.rs`、`desk.rs` で自身を起動する箇所は、`std::env::current_exe()` で解決した実パスを使う。
- **PATH**: `env_clear()` して `PATH=/usr/bin` に固定している箇所（`prefs.rs`、`sessions.rs`、`desk.rs`）は、NixOS では `/run/current-system/sw/bin` を前に足す。モジュールの `systemd.services.underlay-agent.path` に `systemd`、`kmod`、`coreutils`、`util-linux`、`desktop-file-utils`、`cryptsetup` を入れる。
- **ナチュラルスクロール**: `scroll.rs` は gsettings ではなく `dconf write /org/gnome/desktop/peripherals/{touchpad,mouse}/natural-scroll` を使う。NixOS では gsettings のスキーマがパッケージごとに分かれており、`env_clear()` 後の環境では見つからないため。失敗したときはログを出す。
- **時刻**: `/usr/share/zoneinfo` が無ければ `/etc/zoneinfo` を見る。モジュールで `time.timeZone = lib.mkDefault null` にし、timedated による変更を許可する。
- **Touch ID (PAM)**: NixOS では `/etc/pam.d` を書き換えられない。
  - モジュールで `security.pam.services.sudo.rules.auth.underlay` を宣言する（`pam_exec`、`modulePath` を明示、`order` を `unix` より前、実行パスはパッケージ参照）。`polkit-1` には `security.polkit.enable` のときだけ宣言する
  - agent 側は `touch-config` を受けたら有効・無効の状態を保持し、無効なら問い合わせずに即 `no` を返す。初期状態は無効。NixOS では `configure()` のファイル書換を行わない
- **Mac アプリ連携**: `.desktop` の置き場所 `/usr/local/share/applications` とアイコン `/usr/local/share/underlay/mac-apps` を、NixOS では `/var/lib/underlay/share/...` に切り替える。モジュールでは次を行う。
  - `systemd.tmpfiles.rules` でディレクトリを作る
  - `XDG_DATA_DIRS` に（リスト形式でマージして）追加する
  - agent パッケージを `environment.systemPackages` に入れ、`mac-open` に PATH が通るようにする
- **ディスク暗号化** (`unlock.rs`): Arch 版と同じ `unlock`（鍵の取得、初回の暗号化）を、systemd initrd のサービス `underlay-unlock`（`nix/modules/underlay-disk.nix`）から呼ぶ。
  - `prepare()` は NixOS では `/etc/nixos/disk.nix`（`underlay.disk.volume` と `underlay.disk.partition`）を書き、`nixos-rebuild boot` で次の起動用のシステムを作る。`nixos-rebuild` は agent のサンドボックス外（`systemd-run`）で動かす。ゲストの `flake.nix` は `disk.nix` があればモジュールに加える
  - 設定があるときだけ、initrd に `dm_crypt`・vsock・agent・cryptsetup・e2fsprogs を入れる。暗号化しないマシンの initrd は変わらない
  - Mac から鍵が得られなければ `systemd-cryptsetup attach`（`tries=0`）がコンソールでパスフレーズを求める
  - ルートは暗号化後も `/dev/disk/by-label/root` で参照する。ボリュームを開いた `/dev/mapper/root` に同じラベルのファイルシステムがあるため。暗号化に時間がかかるので、ルートの `x-systemd.device-timeout` は 0（無制限）にする

### 2.5 ゲスト設定とデスクトップ
**原則: `/etc` を直接書き換えず、すべて NixOS の設定として宣言し、`nixos-rebuild switch` で反映する。**
- **nix の設定**: `nix.settings.experimental-features = [ "nix-command" "flakes" ]`。
- **ファイルシステム**: `fileSystems."/"` は `/dev/disk/by-label/root`、`fileSystems."/boot"` は `/dev/disk/by-label/ESP` で定義する。ビルダーが入れた toplevel が、どのディスクでもそのまま起動できるようにするため。ESP は NixOS 標準のマウントにし、Arch 版の `underlay-esp.service` は移植しない。
- **firstboot**:
  - `After=systemd-repart.service systemd-growfs-root.service`。8GiB のディスクが広がってからデスクトップを入れる
  - `users.mutableUsers = true`。アカウントは `useradd -U -m -G wheel,networkmanager -s /run/current-system/sw/bin/bash` で作る。`-U` で同名グループ（GID 1000）を作り、`underlayd` の共有フォルダの所有者 `1000:1000` と揃える
  - sudo は NixOS 標準の `wheel` 設定を使う（`/etc/sudoers.d` は書かない）
  - ホスト名・自動ログインのユーザー・デスクトップは `/etc/nixos/local.nix` に書き出し、`nixos-rebuild boot --no-update-lock-file` で作る。切替（`switch-to-configuration switch` と `default.target` の起動）は firstboot の終了後に `systemd-run` で行う。切替が起動する表示マネージャーと tty1 の getty は firstboot の後に並んでおり、firstboot の中で待つと互いに待ち合うため
  - 一般ユーザーの判定は UID 1000〜29999。NixOS のビルド用ユーザー（`nixbld`）は 30001 以降を使う。agent の判定も同じ
  - firstboot のサービスには `restartIfChanged = false`、`stopIfChanged = false` を付け、切替中に止められないようにする
  - `local.nix` があるので、toplevel はビルダーが入れたものと完全には一致しない。ゲスト内で発生するのは評価と、軽い derivation（`etc`・toplevel）の生成だけで、パッケージはすべてキャッシュから取得する
- **デスクトップ**:
  - `plasma` / `hyprland` / `gnome` の toplevel のうち cache.nixos.org に無いものは、同梱キャッシュに入れる
  - Plasma は Arch 版と同じ範囲にし、`environment.plasma6.excludePackages` で KDE の付属アプリ（kate、okular、elisa など）を外す。Qt5 の連携も入れない
  - Chromium のフラグは `chromium.override` ではなく、キャッシュ済みのパッケージの前に置く小さなスクリプトで渡す。override はラッパーをゲスト内でビルドさせ、そのためにコンパイラのダウンロードが要るため
  - 起動は表示マネージャーの自動ログインにし、`services.displayManager.autoLogin` で統一する。GNOME は GDM、Plasma と Hyprland は SDDM（Wayland）。Arch 版の `getty` の drop-in と `underlay-session.sh` は移植しない
  - ネットワークは最初から NetworkManager にし、networkd からの切替をなくす
  - GNOME の dconf は `programs.dconf.profiles` で設定する
  - Plasma: 自動ログインでは KWallet が開かないため、`kwalletrc`（`Enabled=false`）の初期配布は続ける
  - Hyprland: `programs.hyprland.withUWSM = true` で `graphical-session.target` を起動し、Polkit エージェントを `systemd.user.services` で起動する。`hyprland.lua` の `/usr/lib/polkit-gnome/...` は使わない。安定版の Hyprland が 0.55 未満なら Lua 設定は読まれないため、従来形式の設定を用意する
  - Chromium: `/etc/chromium-flags.conf` は NixOS では読まれない。`chromium.override { commandLineArgs = [...]; }` で渡す
  - パッケージ名の差に注意する（例: `noto-fonts-emoji` → `noto-fonts-color-emoji`）
  - ホームへの初期設定の配布は Arch 版と同じく「既存ファイルは上書きしない」。所有者は `id -gn` で求めたグループにする
- **その他の移植**:
  - libinput quirks → `environment.etc."libinput/local-overrides.quirks"`（`/etc/libinput` で読まれるのはこのファイル名だけ）
  - Mesa/Zink の環境変数 → `hardware.graphics.enable`、`environment.sessionVariables`、`environment.etc."environment.d/50-underlay-mesa.conf"` の両方に置き、ログインシェルにも systemd のユーザーサービスにも届くようにする。安定版の mesa に virtio（Venus）の ICD と Zink が入っていることを確認する
  - コンソール → `console.font = "ter-v32n"`、`console.packages = [ pkgs.terminus_font ]`、`i18n.defaultLocale`
  - `serial-getty@hvc0` の `TERM=vt220`
  - logind → `services.logind.settings.Login`（`HandlePowerKey=poweroff`、`PowerKeyIgnoreInhibited=yes`）
  - sleep → `systemd.sleep.extraConfig`（hibernate 系を無効）
  - suspend の drop-in → `underlay-agent suspend` をパッケージ参照で呼ぶ
  - `boot.kernelModules` に `underlay_power`、`virtiofs`
  - mount-shares → systemd unit（`path` に `util-linux`、`coreutils`）
  - `services.fstrim.enable`、`var-lib-machines.mount` のマスク
- **イメージを小さくする**: `documentation.enable = false`、`programs.command-not-found.enable = false` など。

### 2.6 ゲストのパッケージ更新
- `underlay-repo` 共有と `sync-repo`（pacman リポジトリ）は NixOS では使わない。アプリは NixOS マシンに `--share-ro underlay-repo` を渡さない。
- 更新は `nix flake update && nixos-rebuild switch`。nixpkgs は underlay に揃えているので、nixpkgs 由来のパッケージは cache.nixos.org から取得できる。カーネルや agent が変わった場合はゲスト内でビルドする。

### 2.7 Arch 版との共存（マシンごとにディストリを選ぶ）
- 1つのアプリで Arch と NixOS の両方を扱い、**マシン作成時にディストリを選ぶ**。
- ホスト側のディストリ依存の分岐は `Distro` 型1か所に集約する。
- データ:
  - `machine.json` に `distro`（`arch` | `nixos`）を追加する。未指定は `arch` とし、既存マシンはそのまま動く
  - `base.img` はディストリ別（NixOS は `base-nixos.img`）。NixOS のビルダーはバンドルの `Resources/nixos/builder/` に置く（Arch は `Resources/builder/` のまま）
- 初回起動ウィンドウ:
  - 「ディストリ選択」を追加する
  - 選んだ `Distro` を `prepare` クロージャ（`main.swift:146`）に渡し、`machine.json` に記録してから `Bundled.prepareDisk(distro:)` を呼ぶ
  - ダウンロードの要否の判定（`Onboarding.swift:91`）もディストリ別にする
  - 文言（pacman / nix など）と予約ユーザー名（NixOS では `gdm`、`sddm`、`messagebus`、`nscd`、`nixbld*` など）をディストリで出し分ける
- 設定画面:
  - マシン一覧（`Settings.swift:216-237`）にディストリを表示する
- コマンド: `--build-image`（`main.swift:52-64`）とリモート操作の `onboard`（`Remote.swift:41-42`）でディストリを指定できるようにする。

### 2.8 アプリ名・バンドル ID の分離
- 本家 Underlay と同じ Mac で共存できるよう、以下を `Underlay NX`（バンドル ID `io.github.ria3100.underlay-nx`、接頭辞 `underlay-nx`）に分ける。
  - アプリ名・`CFBundleName`・`CFBundleExecutable`・`CFBundleIdentifier`（`host/Info.plist`、`dist/bundle.sh`）
  - `~/Library/Application Support/Underlay`、`~/Library/Logs/Underlay`（`Bundled.swift:43-56`）
  - キーチェーンのサービス名とラベル（`DiskLock.swift:38,56`）
  - 一時ファイル・ソケットの接頭辞 `underlay-<pid>` とその掃除処理（`Bundled.swift:115,148`、`ImageBuild.swift:84`、`Control.swift:15`、`crates/underlayd/src/{agent,hostopen,diskkey}.rs`、`crates/underlay-cli/src/main.rs`）
  - CLI 名とシンボリックリンク `/usr/local/bin/underlay`（`Bundled.swift:163`）
  - 配布物の名前（`dist/bundle.sh`、`dist/dmg.sh`、`dist/release.sh`、`.github/workflows/build.yml`）
  - 画面に出るアプリ名（`Onboarding.swift`、`Settings.swift`、`Interface.swift`）
  - D-Bus 名 `org.underlay.Host` はゲスト内だけで使うので変更しない
- 名前は Swift と Rust それぞれで1か所の定数に集約し、upstream との差分を小さく保つ。
- アイコンと配色:
  - アプリのアイコンは NixOS のロゴ（2 色の立体）と Apple のロゴにし、配色も NixOS の青（`#7EBAE4`、`#5277C3`）にする。ロゴは nixpkgs の `nixos-icons`（CC-BY 4.0）を元に、macOS で描ける平らな SVG に描き直して `dist/icon/` に置く
  - Arch のマシンの画面（初回起動の画面）とメニューバーでは、そのマシンのディストリのロゴを使う（`AppIcon-arch.icns`、`logo-arch.svg` / `logo-nixos.svg`）

### 2.9 CI と配布
- 個人用のため、CI は最低限にし、外部サービス（Cachix など）は使わない。
- NixOS 用ビルダーと同梱キャッシュは、手元（開発用 VM）でビルドして `dist/bundle.sh -N … -c …` で同梱する。
- CI（`build.yml`）は NixOS 用ビルダーを作れないため、手動実行のみとする（Arch のビルダーだけの dmg を成果物に残す）。タグの push では動かさない。
- リリースは手元で `dist/dmg.sh` の後に `dist/release.sh` で作る。タグは `nx-v<version>-<commit>`（本家のタグ `v<version>` と重ならないように）。HEAD が origin のいずれかのブランチに push 済みであることを求める。

### 2.10 バイナリキャッシュ
- **アプリに同梱するファイル形式のキャッシュ**（`Resources/nixos/builder/cache/`）を使う。外部のキャッシュサービスは使わない。
- 置くのは cache.nixos.org に無いもの（カーネル、agent、構成固有の derivation）だけ。システムのクロージャ全体をコピーしてから、cache.nixos.org にあるものを除いて作る。
- 署名は手元の鍵で行い、ビルダーは同梱の公開鍵（`cache/key.pub`）で検証する。

## 3. 進め方（フェーズ）

1. **起動確認**
   - 1a: カーネル + 最小 NixOS を `underlayd --kernel --initrd` で直接起動し、ログインプロンプトを出す
   - 1b: Arch と同じ GPT・ラベルのディスクを EDK2 + systemd-boot から起動し、`systemd-repart` と `growfs` による拡張まで確認する。開発用ディスクは `image.repart`（systemd-repart）で作る（`nix/hosts/dev.nix`、`nix build .#dev-image`）。Nix DB はイメージ内の `/nix-path-registration` から初回起動時に読み込む
   - aarch64-linux のビルドは、開発用 VM（NixOS ゲスト）で行う
2. **agent とゲスト設定**
   - 2a: 画面なしで動く機能（agent、共有フォルダ、時刻、電源、ポート転送、`underlay` CLI、Touch ID）
   - 2b: 開発用イメージに最小のコンポジタを入れ、画面まわり（Venus/Zink、ペーシング、入力、音、クリップボード）を確認する
3. **CI**: 外部サービスを使わない最低限にする。キャッシュは同梱キャッシュで代える（2.10）
4. **アプリの分離と共存**: アプリ名・バンドル ID・保存先の分離、`machine.json` の `distro`、ディストリ選択 UI
5. **ビルダーと初回起動**: NixOS 用ビルダー、firstboot、デスクトップ（Plasma / Hyprland / GNOME）
6. **配布**: bundle、リリース
7. **ディスク暗号化と起動の高速化**: systemd initrd のサービスから agent の `unlock` を呼ぶ（2.4）

## 4. 決定事項

| 項目 | 決定 |
|---|---|
| イメージの配り方 | Arch 版に合わせ、初回にビルダー VM でネットから組み立てる |
| ビルダーが入れるシステム | アプリ同梱のマニフェストのもの。アプリの更新後に作り直す |
| nixpkgs | 安定版 `nixos-26.11` |
| カーネル | upstream の Arch 版と同じソース・パッチ・config |
| Arch 版との関係 | 共存。マシンごとに選ぶ |
| バイナリキャッシュ | アプリ同梱のファイル形式のキャッシュ（cache.nixos.org に無いものだけ）。外部サービスは使わない |
| CI | 最低限。外部サービスを使わない |
| 表示マネージャー | GNOME は GDM、Plasma と Hyprland は SDDM。自動ログインで起動 |
| ファイルシステムの参照 | ラベル（`root` / `ESP`） |
| アプリ名 | `Underlay NX` |
| バンドル ID | `io.github.ria3100.underlay-nx` |
| CLI 名・一時ファイル等の接頭辞 | `underlay-nx` |
| Mac 側の開発環境 | flake の devShell（`nix develop`）。Homebrew は使わない |
| ゲストのメモリ | virtio-balloon の free page reporting（REPLACE モード）で、ゲストが空けたメモリを Mac に返す |
| ゲストのファイルキャッシュ | メモリの 25% まで。超えた分は 30 秒ごとに memory.reclaim で回収する |
