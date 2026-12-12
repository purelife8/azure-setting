# Azure Filesの構築とIdMによる自動マウント

記録日：2026-12-12

minosのLinux共有領域として、1つのAzure Files NFS共有を作成する。
共有内のディレクトリを分け、IdMのautomountで `/home` と `/opt/apps` に割り当てる。
VMの前提は[作成手順](README.md)、IdM・統合DNSの前提は[IdMサーバー導入](idm-server.md)を参照する。
ユーザーの追加は[IdMユーザー管理](idm-users.md)を参照する。

## 1. 構成と前提

| 項目 | 設定 |
|---|---|
| リソースグループ | `rg-weekend` |
| ファイル共有名・マウント名 | `minos-home-1234` |
| リソースプロバイダー | `Microsoft.FileShares`（ストレージアカウントを作らない方式） |
| リージョン | Japan East |
| メディア・課金モデル | SSD、プロビジョニング済みv2 |
| プロトコル | NFS 4.1 |
| 冗長性 | LRS |
| プロビジョニング済み容量 | 32 GiB |
| IOPS・スループット | 手動指定、3000 IOPS・100 MiB/秒 |
| ルートスカッシュ | なし（NoRootSquash） |
| 転送中の暗号化を要求 | 有効 |
| パブリックエンドポイント | 有効、選択した仮想ネットワークからのみ許可 |
| 許可するVNet・サブネット | `vnet-japaneast-1` / `snet-japaneast-1`（`172.16.0.0/24`） |
| プライベートエンドポイント | 今回は作成しない |
| マウントするOS | minosのRHEL 9.8 |
| マウントヘルパー | AzNFS（導入時に確認したバージョン：`3.0.21-1`） |
| IdM automountロケーション | `lab` |

| Azure Files内のディレクトリ | minosでのパス | 用途 |
|---|---|---|
| `home` | `/home` | IdMユーザーの共有ホーム |
| `opt` | `/opt/apps` | Linux用の共有ソフトウェア |
| 共有ルート | `/mount/minos-home-1234` | 初期設定・確認用の手動マウント |

容量・IOPS・スループットは1つの共有全体で使用する。ディレクトリごとに32 GiBを確保する構成ではない。
プロビジョニング済みv2は確保した容量・性能に基づく課金であり、VMの停止によって共有の課金も停止するわけではない。

NFSの所有者・権限にはUID/GIDを使う。IdMはユーザーIDとマウント設定を管理するが、Azure Files NFSへのKerberos認証を提供する構成ではない（`sec=sys`）。
NoRootSquashでは許可ネットワーク内のクライアントのrootが共有を管理できるため、接続元は管理下のサブネットに限定する。
今回の構成では、rootによるホーム作成・所有者設定をこの設定で行った。

Windowsとの共用 `/share` は別のSMB共有として構築する予定であり、本書では作成していない。
このNFS共有をSMBでも同時公開する設定ではない。

## 2. Azure PortalでNFS共有を作成する

### 2.1. 作成画面の選択

ファイル共有の作成で、`Microsoft.FileShares` の［ファイル共有］を選ぶ。
今回使用したのは［クラシックファイル共有］（`Microsoft.Storage`）ではない。
Portalの表示や最小値は変更されることがあるため、作成時の画面でも確認する。

［基本情報］には構成表の値を指定する。
容量は32 GiB、IOPSとスループットは手動指定で3000・100にする。
［詳細］でルートスカッシュなし、転送中の暗号化を要求、マウント名 `minos-home-1234` を指定する。

［ネットワーク］では次を指定する。

1. パブリックエンドポイントへのアクセスを有効にする。
2. アクセススコープを［選択した仮想ネットワークから有効］にする。
3. `vnet-japaneast-1` と `snet-japaneast-1` を選択する。
4. サービスエンドポイントの有効化を求められた場合は、対象サブネットで有効にする。
5. 今回はプライベートエンドポイントを追加しない。

これはサービスエンドポイントを利用する構成であり、「パブリックエンドポイント有効」だけでインターネット全体からのNFSアクセスを許可するものではない。
NSG等で送信を制限している場合は、NFSのTCP 2049やAzNFSのパッケージ取得・TLS関連の通信も考慮する。

［レビューと作成］で構成を確認し、作成する。

### 2.2. 接続先を確認する

作成した共有で［接続］または［Linuxから接続］を開き、ディストリビューションをRHEL/CentOSにする。
マウントパスは `/mount/minos-home-1234` とする。

Portalの `mount -t aznfs` コマンドから、**実際のホスト名とエクスポートパス**を取得する。
新しい `Microsoft.FileShares` 方式の接続先を、従来のストレージアカウント用のホスト名から推測しない。

以降の `<NFS_HOST>` と `<NFS_EXPORT>` は実際の値へ置き換える。

```text
<NFS_HOST>   : Portalのmountコマンドで、コロンの前にあるホスト名
<NFS_EXPORT> : コロンの後にある、/で始まる共有ルートのパス
```

この手順ではホスト名を変数にするが、IPアドレスを固定値として登録しない。
パスに含まれる共有名にはPortalのマウント名を使う。

## 3. AzNFSを導入して手動マウントする

この節はminosの `azureadmin` で実行する。

```bash
sudo dnf install -y https://packages.microsoft.com/config/rhel/9/packages-microsoft-prod.rpm
sudo dnf install -y aznfs autofs nfs-utils
```

転送中の暗号化を要求しているため、`mount -t aznfs` を使用する。
OS全体を更新する `dnf update` はこの作業の必須手順に含めない。

```bash
NFS_HOST='<NFS_HOST>'
NFS_EXPORT='<NFS_EXPORT>'
NFS_ROOT="${NFS_HOST}:${NFS_EXPORT}"

sudo mkdir -p /mount/minos-home-1234
sudo mount -t aznfs "$NFS_ROOT" /mount/minos-home-1234 \
  -o vers=4,minorversion=1,sec=sys,nconnect=4
```

変数の設定を省きたい場合は、Portalに表示された下段の `mkdir` と `mount` をコピーして実行してもよい。

```bash
findmnt -M /mount/minos-home-1234
systemctl is-active aznfswatchdogv4
sudo ls -la /mount/minos-home-1234
```

`nfs4`、サービスの `active`、エラーのない一覧表示を確認する。
AzNFSのTLS用ローカルプロキシを使うため、実際のNFSマウントのSOURCEに `127.0.0.1:` が表示されるのは正常。
暗号化はマウントオプションの `sec=sys` ではなく、AzNFSによるTLSで提供される。

確認後に共有内へディレクトリを作る。
マウントできていない状態で、このローカルパスへファイルを作らない。

```bash
sudo mkdir -p /mount/minos-home-1234/home /mount/minos-home-1234/opt
sudo chown root:root /mount/minos-home-1234/home /mount/minos-home-1234/opt
sudo chmod 0755 /mount/minos-home-1234/home /mount/minos-home-1234/opt
```

## 4. azureadminのホームをローカルに移す

`/home` を共有で覆う前に、ローカル管理者のホームを `/localhome/azureadmin` に変更する。
AzNFS自身は `/opt/microsoft/aznfs` を使用するため、共有ソフトウェアは `/opt` 全体ではなく `/opt/apps` にマウントする。

### 4.1. 管理者セッションを終了する

`azureadmin` のSSH・RDP・tmux等の処理を終了する。
`sudo -i` でrootになっただけでは元のユーザーのプロセスが残るため、ホーム変更はAzure Portalから実行する。

### 4.2. Portalの実行コマンドで移行する

minos →［操作］→［実行コマンド］→［RunShellScript］で実行する。root権限なので `sudo` は付けない。
これは移行前の新規パスに対する手順であり、コピー先が既にあれば内容を確認してから対応する。

```bash
set -eu

if pgrep -u azureadmin >/dev/null; then
    echo "azureadmin のプロセスが残っています。終了してから再実行してください。"
    pgrep -a -u azureadmin
    exit 1
fi

dnf install -y policycoreutils-python-utils

if [ -e /localhome/azureadmin ]; then
    echo "/localhome/azureadmin が既に存在します。内容を確認してください。"
    exit 1
fi

install -d -o root -g root -m 0755 /localhome
cp -a /home/azureadmin /localhome/
semanage fcontext -a -e /home /localhome
restorecon -RFv /localhome
usermod -d /localhome/azureadmin azureadmin
getent passwd azureadmin
```

`.ssh` を含めてコピーし、SELinuxにも `/home` と同じラベル規則を登録する。
途中失敗後の再実行では、コピー先の存在やSELinux規則の登録状況も確認する。元のホームを削除してやり直さない。

PCから `ssh minos-admin` で接続し、次を確認する。

```bash
echo "$HOME"
pwd
sudo -v
```

両方のパスが `/localhome/azureadmin`、sudoが成功すれば移行確認完了。
今回もこの結果を確認した。元の `/home/azureadmin` は移行中の控えとして残した。
ホーム共有の有効化後は元のローカル領域が隠れるため、そのままのパスから参照できるとは限らない。

共有を有効にする前の移行だけを戻す場合は、`azureadmin` をログアウトさせ、Portalの実行コマンドで次を実行できる。

```bash
usermod -d /home/azureadmin azureadmin
```

`/home` を共有化した後は先にマウント構成も戻す必要があるため、このコマンド単独では復旧しない。

## 5. IdMにマウント設定を登録する

`/home` に他の既存ユーザーのデータがある場合は、所有者のUID/GIDを維持して共有側へ移してから有効化する。
今回のユーザー `asano` は、共有マウントができてから新規作成した。

minosでrootシェルに切り替える。以降の手順はrootで実行する。

```bash
sudo -i
kinit admin
```

前のユーザーシェルの変数は引き継がれないため、実際の接続先を再設定する。

```bash
NFS_HOST='<NFS_HOST>'
NFS_EXPORT='<NFS_EXPORT>'
NFS_ROOT="${NFS_HOST}:${NFS_EXPORT}"
```

```bash
ipa automountlocation-add lab

ipa automountkey-add lab auto.direct \
  --key=/home \
  --info="-fstype=aznfs,rw,vers=4,minorversion=1,sec=sys,nconnect=4 :${NFS_ROOT}/home"

ipa automountkey-add lab auto.direct \
  --key=/opt/apps \
  --info="-fstype=aznfs,rw,vers=4,minorversion=1,sec=sys,nconnect=4 :${NFS_ROOT}/opt"

ipa automountlocation-tofiles lab
```

`lab` の新規作成に伴い `auto.master` と `auto.direct` が作成される。
キーは絶対パスの直接マップとし、`fstype=aznfs` でAzNFSを呼び出す。
情報文字列ではNFS接続先の前にも `:` を付ける。
既存環境で「既に存在する」と表示された場合は、まず設定を確認する。
更新する場合は `automountkey-mod` を使い、既存ロケーション全体を削除しない。

## 6. minosでautofsを構成する

```bash
mkdir -p /opt/apps
setsebool -P use_nfs_home_dirs on

ipa-client-automount --location=lab
```

表示されたサーバー・ロケーションを確認して `yes` と入力する。
IdMサーバー上でマウントする場合も、このホスト自身のautofs設定が必要。

```bash
systemctl stop autofs
sss_cache -E
systemctl enable --now autofs

ls -la /home/
ls -la /opt/apps/
findmnt -M /home
findmnt -M /opt/apps
```

この停止・開始は初期設定時に行う。運用中に再実行するときは、他の共有利用者と利用中のマウントを確認する。

両方に `nfs4` の行が表示されればマウント成功。
今回の `/home` には元の `/dev/mapper/rootvg-homelv`（XFS）もあり、`findmnt` にXFS、autofs、NFSの重なりが表示された。
共有がマウントされると上側のNFSが見え、元のXFS内のファイルは削除されない。

同じ共有を参照することと、rootでの書き込みを確認する場合：

```bash
home_test=$(mktemp /home/.mount-test.XXXXXX)
opt_test=$(mktemp /opt/apps/.mount-test.XXXXXX)
ls -l "/mount/minos-home-1234/home/${home_test##*/}"
ls -l "/mount/minos-home-1234/opt/${opt_test##*/}"
rm -- "$home_test" "$opt_test"
```

この確認は手動マウントが残っている初期設定時に使う。
`/mount/minos-home-1234` は確認用で、今回 `/etc/fstab` には登録していない。
日常利用と起動後のマウントはIdMの設定を取得するautofsで行う。

## 7. 起動直後のDNS解決失敗に対処する

### 7.1. 発生した現象と原因

再起動直後の最初の `asano` のSSH接続で、次の警告が出た。

```text
Could not chdir to home directory /home/asano: No such file or directory
```

その時点では `/home` にautofsはあるが、NFSのマウントがなかった。
少し後に `/opt/apps` のマウントが成功し、`cd /home/asano` での再アクセスも成功した。
起動後のログの先頭に、初回の `/home` マウントで次のエラーを確認した。

```text
Failed to resolve the IP address for <NFS_HOST>!
```

AzNFS監視サービスは、この最初のマウント要求より前に起動していた。
このため、単にAzNFSの起動を先にするだけではなく、実際の名前解決とマウント完了を確認する方式にした。
minos自身が統合DNSを利用していることから、起動直後のDNS準備との競合が考えられる。
ログで確認できた直接の失敗原因は名前解決であり、DNSの内部準備のどの処理が遅れたかまでは特定していない。

### 7.2. 共有ホームの準備確認サービス

rootで実行する。`NFS_HOST` はPortalで確認した実際の値にする。
このブロックのヒアドキュメントは、ホスト名をunitへ埋め込むために変数展開する。

```bash
NFS_HOST='<NFS_HOST>'
getent ahostsv4 "$NFS_HOST"

cat > /etc/systemd/system/minos-shared-home-ready.service <<EOF
[Unit]
Description=Wait for Azure Files DNS and shared home
Wants=network-online.target autofs.service aznfswatchdogv4.service
After=network-online.target autofs.service aznfswatchdogv4.service

[Service]
Type=oneshot
ExecStart=/usr/bin/timeout 120 /bin/bash -c 'until /usr/bin/getent ahostsv4 ${NFS_HOST} >/dev/null && /usr/bin/ls /home/ >/dev/null 2>&1 && /usr/bin/findmnt -rn -M /home -t nfs4 >/dev/null; do /usr/bin/sleep 2; done'
TimeoutStartSec=130
RemainAfterExit=yes
EOF
```

DNSが解決できること、`/home/` にアクセスできること、実際に `nfs4` でマウントされたことを順に確認し、失敗時は2秒間隔で再試行する。
確認処理には `timeout 120` を付けている。依存サービスの起動待ちなど、OS全体の起動時間が120秒以内という意味ではない。

### 7.3. SSHの起動順に組み込む

```bash
mkdir -p /etc/systemd/system/sshd.service.d

cat > /etc/systemd/system/sshd.service.d/30-shared-home.conf <<'EOF'
[Unit]
Wants=minos-shared-home-ready.service
After=minos-shared-home-ready.service
EOF

systemctl daemon-reload
systemd-analyze verify \
  /etc/systemd/system/minos-shared-home-ready.service \
  /usr/lib/systemd/system/sshd.service
```

設定エラーがあれば修正してから先へ進む。

```bash
systemctl start minos-shared-home-ready.service
systemctl status minos-shared-home-ready.service --no-pager
```

`active (exited)` は準備確認に成功して終了した状態。
このサービスは `sshd.service` のWantsから起動するため、別途 `enable` は不要。
起動順の変更は次回起動に備えるもので、ここでSSHサービスを再起動する必要はない。

`After` によりSSHサーバーの起動を待たせるため、待機中は `minos` と `minos-admin` のどちらも接続できない。
この間に `Connection refused` が出ることがある。
準備確認は最大120秒で打ち切り、Wantsによる弱い依存にしているため、その失敗だけでSSHの起動を禁止しない。
タイムアウト後にSSHが起動しても、共有ホームが利用可能になったことまでは保証しない。サービスの終了状態も確認する。

### 7.4. 再起動後の確認

再起動はローカル管理者 `azureadmin` の接続で実行する。

```bash
sudo reboot
```

PCから `ssh minos`（[接続設定](idm-users.md)の `asano` 用の別名）で接続し、次を確認する。

```bash
whoami
pwd
ls -la /opt/apps/
findmnt -M /home
findmnt -M /opt/apps
```

`asano` と `/home/asano`、両マウント先の `nfs4` を確認する。
管理者接続では次も確認する。

```bash
sudo systemctl status minos-shared-home-ready.service --no-pager
sudo journalctl -b -u minos-shared-home-ready.service --no-pager
```

今回の修正後は、再起動直後のSSH拒否、その後の `azureadmin` と `asano` の接続成功、および `asano` のホーム警告が出ないことを画像で確認した。
修正後の準備確認サービスの成功終了状態と、両マウント先の最終 `findmnt` 出力は未提示のため、確認項目として残す。

### 7.5. 待機設定を解除する場合

SSHの起動待ちだけを解除する場合、rootまたはPortalのRunShellScriptで次を実行する。
IdMのマップや共有データは削除しない。

```bash
rm -f /etc/systemd/system/sshd.service.d/30-shared-home.conf
systemctl daemon-reload
```

これで次回のSSH起動時に準備確認を要求しなくなる。自動マウント側のDNS問題が解消される操作ではない。

## 8. 運用時の確認

### ログの採取

管理者接続から実行する。

```bash
sudo systemctl is-active autofs aznfswatchdogv4
sudo journalctl -b -u autofs --no-pager
sudo journalctl -b -t aznfs --no-pager
```

ログ末尾がTLSの接続記録で埋まっている場合は、先頭も確認する。

```bash
sudo journalctl -b -u autofs --no-pager | grep -v 'stunnel\[' | head -n 60
sudo journalctl -b -t aznfs --no-pager | head -n 60
```

`findmnt` でautofsだけが見えても、まだアクセスしていない状態では正常な場合がある。
対象へアクセスしてから、NFSの行とログを確認する。
ホームへ入れない場合も、共有内のユーザーディレクトリを再作成する前にマウント状態を確認する。

### 他のLinux VMへ展開する場合

IdMにマップを追加しただけでは、各VMのローカル設定は完了しない。
対象VMのIdM登録、AzNFS・autofs・nfs-utilsの導入、SELinux設定、`ipa-client-automount --location=lab` と通信経路の確認を行う。
`/home` と `/opt/apps` はこのロケーションを利用する各VMのマウント先になるため、既存データとローカル管理者のホームも事前に確認する。
起動時の待機設定はVMごとの設定で、今回のminos用unitがIdM経由で自動配布されるわけではない。

## 9. 確認済みの範囲

| 項目 | 結果 |
|---|---|
| NFS共有の作成・暗号化付き手動マウント | 成功、NFSv4.1とAzNFS監視サービスactiveを確認 |
| azureadminのローカルホーム移行 | SSH接続、`HOME`・`pwd`、sudoを確認 |
| IdMマップからの `/home`・`/opt/apps` マウント | 両方の `nfs4` を確認 |
| asanoによる共有ホームの利用 | ファイル作成・削除、所有者を確認 |
| 再起動直後の不具合 | 初回のAzure Filesホスト名解決失敗をログで確認 |
| 待機対策後の再起動 | 待機後に両ユーザーのSSH成功、ホーム警告なしを確認 |
| 対策後のサービス終了状態・最終マウント一覧 | 未提示、7.4で確認する |
| 他のLinux VMからの利用 | 未確認 |
| Windows用SMB共有 `/share` | 未構築 |

## 10. 参考資料

- [Azure: Microsoft.FileSharesによるファイル共有作成](https://learn.microsoft.com/en-us/azure/storage/files/create-file-share)
- [Azure: NFS共有の機能と制限](https://learn.microsoft.com/en-us/azure/storage/files/files-nfs-protocol)
- [Azure: LinuxでのNFS・AzNFSマウント](https://learn.microsoft.com/en-us/azure/storage/files/storage-files-how-to-mount-nfs-shares)
- [Azure AzNFS mount helper](https://github.com/Azure/AZNFS-mount)
- [RHEL 9: IdMのautomount](https://docs.redhat.com/en/documentation/red_hat_enterprise_linux/9/html/using_external_red_hat_utilities_with_identity_management/using-automount-in-idm_using-external-red-hat-utilities-with-idm)
- [RHEL: カスタムホームとSELinuxのラベル](https://docs.redhat.com/en/documentation/red_hat_enterprise_linux/7/html/system-level_authentication_guide/authconfig-homedirs)
- [systemd: unitの依存と起動順](https://www.freedesktop.org/software/systemd/man/systemd.unit.html)
- [systemd: oneshotサービス](https://www.freedesktop.org/software/systemd/man/systemd.service.html)
