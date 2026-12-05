# メインVM：minos

Azure上で常設する個人用メインVMの構成と設定手順を記録する。
利用人数は1人。設定を変更した際は、このREADMEの構成値と作業状況を更新する。

最終更新：2026-12-06

## 目的と役割

- 開発作業用のLinux環境とリモートデスクトップを提供する。
- RHELのIdentity Management（IdM／FreeIPA）でLinuxユーザーを管理する。
- パブリックIPを持たない一時的なLinux・Windows VMへの接続拠点にする。
- Azure Filesを利用して、Linux VM間でホームディレクトリや共用ソフトウェアを共有する。

IPAと統合DNSのインストーラーは成功し、内部サブネット向けのfirewalld設定も完了した。
UTF-8修正後の`check`は成功。IdMサービス、時刻同期、DNS正引き・LDAP SRV・外部転送をローカルで確認済み。
Kerberos管理者認証とIPA CLIの動作も確認済み。別VMからの疎通は確認待ち。
リモートデスクトップと共有ストレージは構築予定。

## 構成

### 確認済みの値と採用方針

| 項目 | 値 | 備考 |
| --- | --- | --- |
| VM名 | `minos` | Azureリソース名 |
| OS | Red Hat Enterprise Linux 8.10（Ootpa） | `/etc/redhat-release`で確認済み |
| RHELの契約方式 | 通常の従量課金（PAYG）を採用 | BYOSでの構築検討から方針変更。Azure側のイメージ・ライセンス属性は未照合 |
| 更新元 | Azure RHUI | `dnf repolist`で確認済み |
| リソースグループ | `rg-weekend` | |
| リージョン | Japan East（`japaneast`） | |
| 仮想ネットワーク | `vnet-japaneast-1` | |
| サブネット | `snet-japaneast-1` | `172.16.0.0/24` |
| プライベートIPv4 | `172.16.0.4` | AzureのNIC側で静的割り当て |
| パブリックIPリソース | `minos-ip` | 実際のアドレスはAzure Portalで確認 |
| NIC | `minos857` | 作成後のリソース一覧で確認 |
| NSG | `minos-nsg` | 受信規則の詳細は別途確認・記録する |
| SSHキーリソース | `minos_key` | ローカルの秘密鍵ファイルとは別のリソース |
| OSの管理ユーザー | `azureadmin` | PCからのSSH接続を確認済み |

### 選定値と今後の確認項目

以下は構築時に選定・検討した値。作成後のAzureリソースの実値と照合してから確定する。

| 項目 | 選定・検討値 |
| --- | --- |
| VMサイズ | `Standard_D2as_v6`（2 vCPU、8 GiBメモリ） |
| CPUアーキテクチャ | x64 |
| 可用性ゾーン | 2 |
| OSディスク | 64 GiB、Standard SSD LRS |
| セキュリティ | Trusted Launch、Secure Boot、vTPM |

### 内部の名前

| 項目 | 採用値 |
| --- | --- |
| 短いホスト名 | `minos` |
| FQDN | `minos.lab.test` |
| IPAのDNSドメイン | `lab.test` |
| Kerberosレルム | `LAB.TEST` |
| 対応するIP | `172.16.0.4` |

`lab.test`は内部の検証環境で使用する。公開DNSへの登録や独自ドメインの購入は行わない。
ホスト名とIPv4の名前解決は、スクリプトの確認処理を通過済み。

## 作業状況

- [x] 旧Ubuntu VMを削除し、新しいminosを作成
- [x] RHEL 8.10であることを確認
- [x] PCからSSH接続
- [x] Azure RHUIのリポジトリ一覧を確認
- [x] OS更新手順を案内し、再起動後の再接続を確認
- [x] プライベートIPを `172.16.0.4` に固定
- [x] 内部ドメインとFQDNを決定
- [ ] 作成後のVMサイズ・ディスク・ライセンス属性を照合
- [x] FQDNとIPv4のhosts設定を確認
- [x] スクリプトで時刻同期などIPAの導入条件を確認
- [x] IPAサーバーと統合DNSのインストーラーが成功
- [x] UTF-8修正後、IdMサービス・時刻同期・ローカルDNSの動作を確認
- [x] `kinit admin`と`ipa user-find`でKerberos管理者認証を確認
- [ ] 逆引き名とIPAのFQDNの整合性を確認
- [ ] DNS構築後、VNet・クライアント側の名前解決を設定
- [x] ホスト側の公開鍵SSH・SSSD期限チェック・ホーム自動作成を設定
- [x] 設定変更後、別ターミナルからazureadminで新しいSSH接続を確認
- [x] 受け取った公開鍵でIPAユーザー`asano`を登録し、管理者側の属性・OSユーザー検索を確認
- [x] 本人の初回SSHで、シェル利用前のパスワード変更を検証
- [x] 変更後のSSH再接続で、IPAパスワードなし・公開鍵のみでログインできることを確認
- [ ] IPAグループ・sudo権限・SSH公開鍵を設定
- [ ] GUIとリモートデスクトップを設定
- [ ] Azure Filesによる共有を構築
- [ ] NSGとOSファイアウォールの最終設定を記録

## Azure側の設定確認

以下は **Azure Cloud ShellのBash** で実行する。minos上でAzure CLIを実行する前提ではない。

```bash
az vm show \
  --resource-group rg-weekend \
  --name minos \
  --query '{name:name,size:hardwareProfile.vmSize,zones:zones,image:storageProfile.imageReference,licenseType:licenseType,osDiskSizeGiB:storageProfile.osDisk.diskSizeGb,osDiskType:storageProfile.osDisk.managedDisk.storageAccountType,security:securityProfile}' \
  --output json
```

この結果で構成表の未確認項目を更新する。
イメージのofferや `licenseType` を照合し、採用したPAYG方針と実設定が一致していることを確認する。

### プライベートIPの固定

Azure Portalで次の順に開く。

1. 仮想マシン `minos` → ネットワーク設定
2. NIC `minos857` → IP構成
3. 対象のIP構成（通常は `ipconfig1`）
4. プライベートIPの割り当てを「静的」にし、`172.16.0.4` を指定して保存

RHEL内のNIC設定はDHCPのままにする。Azure側で予約したIPをDHCP経由で受け取る。

## Bashスクリプトでのセットアップ

[setup-minos.sh](setup-minos.sh)に、ホスト名設定からIPA・統合DNSの構築と確認までをまとめている。
minosでIPAインストーラーの成功とfirewalld設定を確認済み。UTF-8修正後の`check`も成功。
GUI、Azure Files、Azureの課金設定、NSG、VNetのDNS参照先はこのスクリプトでは変更しない。

### 取得と実行

minosのSSHターミナルで取得する。Azure Cloud Shellでは実行しない。

```bash
mkdir -p ~/azure-setting/main-vm
cd ~/azure-setting/main-vm
curl -fLo setup-minos.sh \
  https://raw.githubusercontent.com/purelife8/azure-setting/main/main-vm/setup-minos.sh
```

内容を確認し、順番に実行する。実行権限の付与は不要。

```bash
# ホスト名、/etc/hosts、cloud-initによる設定維持
sudo bash setup-minos.sh hostname

# IPA・統合DNSを対話形式で導入
sudo bash setup-minos.sh ipa

# 導入後のローカル動作確認
sudo bash setup-minos.sh check
```

引数なし、または`--help`ではヘルプだけを表示し、設定を変更しない。

### 各段階の処理

| 段階 | 処理 |
| --- | --- |
| `hostname` | RHEL 8.10・x64・IPを確認し、既存ファイルをバックアップ。FQDNとhostsを設定し、cloud-initによる上書きを防止 |
| `ipa` | `idm:DL1`の有効化、`dnf distro-sync`、DNSプロファイルと必要パッケージの導入、chrony同期確認、IPAインストーラー起動、firewalld設定、ローカル確認 |
| `check` | ホスト名、IdMサービス、時刻同期状態、DNSのA・LDAP SRV・外部転送を確認し、逆引き結果を表示 |

ホスト名設定前のファイルは`/var/backups/minos-setup/<UTC時刻>/`に保存する。
既存のlocalhost・無関係なホストのエントリを残し、minosの旧エントリを整理する。
cloud-initがある場合は`/etc/cloud/cloud.cfg.d/99-minos-hostname.cfg`でホスト名とhostsの維持を設定する。

IPAの段階では以下の構成を使用する。

- ホスト名：`minos.lab.test`、ドメイン：`lab.test`、レルム：`LAB.TEST`
- サーバーIP：`172.16.0.4`
- DNS転送先：Azure提供DNSの`168.63.129.16`
- CA：IPAの内蔵CA、逆引きゾーン：インストーラーで自動検出
- DNSSEC検証：この検証環境では無効
- 時刻同期：既存のchrony設定を維持し、同期確認後にIPAへ`--no-ntp`を指定

Directory ManagerとIPAの`admin`のパスワードはインストーラーの入力欄で設定する。
両者は別アカウントであり、`azureadmin`とも別。パスワードはスクリプトに埋め込まない。
インストーラーの確認画面では、ドメイン・IP・転送先を確認して進める。
`ipa`の処理はパッケージ更新も行うため、完了まで時間がかかる場合がある。

### ファイアウォールと導入後の作業

firewalldが停止している場合は標準SSHサービス（TCP 22）を許可してから有効にする。
IPAとDNSは、NICの所属ゾーンに送信元`172.16.0.0/24`のrich ruleを追加する。
既存のfirewalldルールは削除せず、再読み込みも行わない。既存ルールの監査・整理は別途行う。

NSGでも内部クライアントから次の通信が可能であることを確認する。

| 送信元 | プロトコル | minos宛てのポート |
| --- | --- | --- |
| `172.16.0.0/24` | TCP | 53、80、88、389、443、464、636 |
| `172.16.0.0/24` | UDP | 53、88、464 |

スクリプトの`check`はローカル確認であり、別VMからの到達性を保証するものではない。
構築後は別VMから`172.16.0.4`へのDNS照会などを検証し、その後VNetや各クライアントのDNS参照先を変更する。
インストーラーがminos自身のリゾルバーを設定する場合があるため、OS側のDNS設定も確認する。

導入成功後、minosでIPA管理者としての認証を確認する。

```bash
kinit admin
ipa user-find
kdestroy
```

ホスト名段階はIPA導入前なら再実行できる。既存の`/etc/ipa/default.conf`を検出した場合、
`hostname`と`ipa`は停止し、既存環境を自動で変更・再インストールしない。
導入途中に失敗した場合も自動アンインストールは行わない。
`/var/log/ipaserver-install.log`とエラーを確認してから復旧する。

### 導入後のUTF-8エラーからの再開

2026-12-06、IPAインストーラーは成功したが、続く`ipactl status`で次のエラーが発生した。

```text
SystemEncodingError: System encoding must be UTF-8, 'ascii' is not supported.
```

原因は旧スクリプトの`export LC_ALL=C`。`export LC_ALL=C.UTF-8`に修正した。
**IPAの再インストールは不要。** 保存済みのスクリプトを最新版に更新し、`check`だけを実行する。
`git clone`済みなら`git pull --ff-only`で更新する。curlで取得した場合は以下を使用する。

```bash
curl -fLo setup-minos.sh \
  https://raw.githubusercontent.com/purelife8/azure-setting/main/main-vm/setup-minos.sh
sudo bash setup-minos.sh check
```

一時的にサービス状態だけ確認する場合は、次のコマンドを使用する。

```bash
sudo env LC_ALL=C.UTF-8 ipactl status
```

IPAのCLIもUTF-8環境で使用する。通常のSSHシェルが非UTF-8の場合は、現在のセッションで次を実行する。

```bash
export LC_ALL=C.UTF-8
kinit admin
ipa user-find
```

`getent hosts`に表示される`fe80::...`はIPv6のリンクローカルアドレスであり、上記の文字コードエラーとは別。
スクリプトは`getent ahostsv4`で`172.16.0.4`に解決することを別途確認している。

### minosでのローカル確認結果（2026-12-06）

`sudo bash setup-minos.sh check`が`Local checks passed.`で完了した。

| 確認項目 | 結果 |
| --- | --- |
| ホスト名とIPv4の名前解決 | `minos.lab.test`、`172.16.0.4`の検証を通過 |
| IdMサービス | Directory Server、Kerberos、DNS、HTTP、CAなど、表示された全サービスが`RUNNING` |
| 時刻同期 | chronyの`Leap status: Normal`、同期判定も成功 |
| DNS正引き | `172.16.0.4`宛てのUDP/TCP両方のAレコード確認が成功 |
| LDAP SRVレコード | `_ldap._tcp.lab.test`の確認が成功 |
| 外部DNS転送 | 外部ホストのAレコードを取得できた |
| 逆引きの表示 | `minos.internal.cloudapp.net.` |

逆引きはAzure側の名前を返しており、IPAのFQDN`minos.lab.test`とは異なる。
インストール画面は既存PTRを検出して`No reverse zone`を選択していた。
現在の`check`は逆引き結果の表示だけを行うため、この成功で正引き・逆引きの一致まで確認できたとは扱わない。
IPA側の逆引きゾーンを用意するかは、クライアント設定を進める際に検討する。

次に、minosの通常のSSHユーザーで管理者認証を確認する。`sudo`は付けない。

```bash
export LC_ALL=C.UTF-8
kinit admin
klist
ipa user-find
```

`kinit`ではIPAの`admin`パスワードを入力する。Directory Managerや`azureadmin`のパスワードとは別。
`klist`の`Default principal`が`admin@LAB.TEST`であることと、`ipa user-find`の成功を確認する。

### IPA管理者認証の確認結果（2026-12-06）

通常のSSHユーザー`azureadmin`で、`sudo`を付けずに次を実行し、成功した。

```bash
export LC_ALL=C.UTF-8
kinit admin
klist
ipa user-find
```

- `klist`の`Default principal`：`admin@LAB.TEST`
- Kerberosチケットキャッシュ：`KCM:1000`
- 取得したTGTのサービスプリンシパル：`krbtgt/LAB.TEST@LAB.TEST`
- `ipa user-find`：`1 user matched`、`admin`を取得
- `admin`の`Account disabled`：`False`

管理者認証の確認時点ではIPA登録ユーザーは初期管理者`admin`のみだった。その後`asano`を登録した。
`azureadmin`はOSのローカル管理ユーザーであり、このIPAユーザー一覧とは別に管理する。
その後、普段使うIPAユーザー`asano`と公開鍵を登録し、SSHでの初回変更と再接続を確認した。
sudo権限とGUIログインは今後設定・検証する。

### 検証範囲

Bash構文、ヘルプ・引数の処理、hosts整形のフィクスチャ検証を実施。
minosではパッケージ導入・IdMインストーラーの成功・firewalld設定・UTF-8修正後のローカルチェック成功を確認済み。
Kerberos管理者認証とIPA CLIも確認済み。別VMからの通信は確認待ち。

## OSの初期設定

以下は **minosにSSH接続したターミナル** で実行する。

### OSと更新元の確認

```bash
cat /etc/redhat-release
sudo subscription-manager identity
sudo dnf repolist
```

確認時のOS表示：

```text
Red Hat Enterprise Linux release 8.10 (Ootpa)
```

更新元には以下のRHUIリポジトリが表示された。

- `ansible-2-for-rhel-8-x86_64-rhui-rpms`
- `codeready-builder-for-rhel-8-x86_64-rhui-rpms`
- `rhel-8-for-x86_64-appstream-rhui-rpms`
- `rhel-8-for-x86_64-baseos-rhui-rpms`
- `rhel-8-for-x86_64-supplementary-rhui-rpms`
- `rhui-microsoft-azure-rhel8`

`subscription-manager identity`では未登録と表示された。
PAYGでAzure RHUIを使う場合、パッケージ更新のために個人のRed Hatサブスクリプションを登録する必要はない。

RHELのソフトウェア料金はAzureの従量課金に含める方針とする。
VM・ディスク・パブリックIPなどの料金は別途発生する。
RHUIの存在やSubscription Managerの登録状態だけで、Azure側の課金設定を判定しない。

### パッケージ更新と再起動

```bash
sudo dnf upgrade --refresh -y
```

更新が正常に完了したら再起動する。

```bash
sudo reboot
```

SSH接続はいったん切れる。起動を待ってPCから再接続する。
再起動後のSSH再接続は確認済み。

### ホスト名の設定（実施済みの手順）

```bash
sudo hostnamectl set-hostname minos.lab.test
```

`/etc/hosts`を編集する。

```bash
sudo vi /etc/hosts
```

既存のlocalhostの行を残し、その下に次のエントリを設定する。

```text
172.16.0.4 minos.lab.test minos
```

- 既存のminosのエントリがあれば修正し、重複させない。
- `127.0.0.1`や`::1`のエントリにminosの名前を割り当てない。
- FQDNを短いホスト名より前に記載する。

確認コマンド：

```bash
hostnamectl --static
hostname -f
getent hosts minos.lab.test
```

期待する出力：

```text
minos.lab.test
minos.lab.test
172.16.0.4  minos.lab.test minos
```

これはminos自身のローカルな名前解決の設定であり、ほかのVM向けのDNS設定は別途必要。

## 公開鍵SSHと初回パスワード変更

採用する登録フローは次のとおり。minosでホスト設定スクリプトの適用は成功した。
別ターミナルからazureadminの新しいSSH接続も確認済み。
**本人の初回SSHでの強制変更、変更成功後の切断、公開鍵による再接続をminos上で確認済み。**
Bash構文、管理者側処理のモック検証（本人として認証しないことを含む）、設定ファイルの再適用・既存設定維持をローカルで検証済み。

1. 登録希望者が手元でSSH鍵を作成し、管理者へ**公開鍵だけ**を渡す。
2. 管理者が公開鍵をIPAへ登録し、ユーザーと初期パスワードを作成する。
3. 作成後、管理者がログイン名・接続先・初期パスワードを本人へ個別に通知する。
4. 本人が秘密鍵を使って、対話端末付きのSSHで初回接続する。
5. 公開鍵の確認後、初期パスワードの入力と新しいパスワードへの変更を必須にする。
6. 変更後は公開鍵でSSH接続し、設定したパスワードはRDPなどで使用する。

管理者は本人に代わって`kinit asano`を実行しない。実行すると通知前に初回変更の要求を消費してしまう。
初期パスワードを作成するのはIPA管理者とし、Directory Managerによる直接のパスワード設定は使用しない。

### SSHホスト側の設定（管理者、初回のみ）

IPAの初期パスワード期限切れだけでは、公開鍵SSHで変更が必ず強制されるとは限らない。
SSSD 2.9以降のIPAアクセス設定を利用し、鍵認証後もパスワード期限をチェックする。

```ini
[domain/lab.test]
ipa_access_order = expire,pwd_expire_policy_renew
ldap_pwd_policy = mit_kerberos
```

`access_provider=ipa`を維持し、IPAのHBACを引き続き使用する。
この設定は初回だけでなく、通常のパスワード有効期限切れにも適用される。
将来のLinuxクライアントにも、同じ期限チェックとPAM設定が必要。

[configure-ssh-onboarding.sh](configure-ssh-onboarding.sh)はminos専用のホスト設定スクリプト。
SSSD 2.9以上・authselectのsssdプロファイル・IPA構成を確認し、以下を設定する。

- SSH認証は公開鍵のみ。PAMのアカウント検査とパスワード変更処理は有効にする。
- IPAからの公開鍵取得に`sss_ssh_authorizedkeys`を使う。既存のローカルauthorized_keysも維持する。
- SSSDで`expire,pwd_expire_policy_renew`を有効にする。
- oddjobとauthselectのホーム自動作成を有効にする。
- SSH/SSSDの設定ファイルをバックアップし、構文と有効設定を検証してサービスへ反映する。

**現在のazureadminのSSH接続を開いたまま**、minos上で実行する。

```bash
curl -fLo configure-ssh-onboarding.sh \
  https://raw.githubusercontent.com/purelife8/azure-setting/main/main-vm/configure-ssh-onboarding.sh
sudo bash configure-ssh-onboarding.sh apply
```

適用後、まず別のターミナルからazureadminで新しくSSH接続できることを確認する。
その後asanoの初回接続を検証する。元の管理者接続は検証完了まで閉じない。
SSSDやPAMの実設定によっては調整が必要なため、設定チェックの成功だけで初回強制変更の実機検証済みとは扱わない。

SSH/SSSDファイルは`/var/backups/minos-ssh-onboarding/run.XXXXXXXX/`へ保存する。
適用中のコマンドエラーでは該当ファイルを戻す。パッケージ追加とホーム自動作成機能は自動で取り消さない。

### ホスト設定の適用結果（2026-12-06）

minosで`sudo bash configure-ssh-onboarding.sh apply`が`Configuration applied.`まで完了した。

| 確認項目 | 実行結果 |
| --- | --- |
| SSSD | `sssd-tools` 2.9.4、導入済み |
| ホーム作成用パッケージ | `oddjob-mkhomedir`導入済み |
| SSSD設定検証 | 適用前・適用後ともvalidatorの指摘0件 |
| SSSD追加設定 | `/etc/sssd/conf.d/99-minos-onboarding.conf`を読み込み |
| SSH公開鍵認証 | `pubkeyauthentication yes`、`authenticationmethods publickey` |
| SSHパスワード認証 | `passwordauthentication no` |
| PAM | `usepam yes` |
| IPA公開鍵取得 | `/usr/bin/sss_ssh_authorizedkeys %u`、実行ユーザー`nobody` |
| ホーム自動作成 | authselectの`with-mkhomedir`を設定し、oddjobd起動処理も完了 |
| サービス反映 | SSSD再起動とsshd再読み込みを含む処理が正常終了 |

ここまでで確認できたのは設定の適用と有効設定の検査。
設定変更後、別ターミナルからazureadminの新しいSSH接続に成功した。
その後、asanoの初回変更強制と、変更後の公開鍵での再接続にも成功した（下記の本人確認結果を参照）。

### IPAユーザーasanoの作成（管理者）

ログイン名は`asano`。管理者側スクリプトが`Administrator-side checks completed.`まで完了し、IPA属性とOSのユーザー検索を確認済み。
本人の初回SSH接続・パスワード変更・変更後の再接続も確認済み。

| 項目 | 設定値 |
| --- | --- |
| IPAログイン名 | `asano` |
| 表示名 | `Hiroyoshi Asano` |
| Kerberosプリンシパル | `asano@LAB.TEST` |
| ホームディレクトリ | `/home/asano` |
| ログインシェル | `/bin/bash` |

受け取った公開鍵をminos上の`~/asano.pub`などに置く。秘密鍵は受け取らない。
今回の1人用環境で、同じPCから同じVMに接続する既存のazureadmin用の鍵をasanoにも使う場合は、
minos上のazureadminの公開鍵を次のように作業用ファイルへコピーできる。

```bash
cp ~/.ssh/authorized_keys ~/asano.pub
```

この例はauthorized_keysにオプションなしの公開鍵が1つだけある場合を想定する。
`create-asano.sh`が公開鍵の形式・件数を検査し、複数行や不適切な形式なら作成前に停止する。
別の鍵を使う場合は、本人から受け取ったその公開鍵を`~/asano.pub`に置く。
秘密鍵は本人のPCに保持する。
管理者の通常のSSHセッションで`sudo`を付けずに実行する。

```bash
curl -fLo create-asano.sh \
  https://raw.githubusercontent.com/purelife8/azure-setting/main/main-vm/create-asano.sh
bash create-asano.sh create ~/asano.pub
```

IPAのadminパスワードで認証し、asanoの初期パスワードを設定する（確認で2回）。
スクリプトは公開鍵の形式とフィンガープリントを確認してから登録し、初期パスワードをファイルやGitへ保存しない。
最後にIPA属性と`id asano`を確認する。**本人としてのパスワード認証や変更は行わない。**
管理者の初期パスワード通知は手動で行う。

管理者側でユーザー属性を確認し直す場合：

```bash
bash create-asano.sh check
```

既存のasanoへ公開鍵だけを追加する場合（既存キーとパスワードは維持する）：

```bash
bash create-asano.sh add-key ~/asano.pub
```

すでに旧スクリプトで初期パスワードを変更済みで、初回変更の流れを改めて検証する場合は、
管理者が意図して初期パスワードを再設定し、本人へ通知する。

```bash
export LC_ALL=C.UTF-8
kinit admin
ipa passwd asano
```

`create`は同名ユーザーがあると停止し、自動でパスワードをリセットしない。

### asanoの管理者側登録結果（2026-12-06）

公開鍵ファイルの受け取り場所は`/home/azureadmin/asano.pub`。
管理者側のスクリプトが以下のメッセージを表示して正常に終了した。

```text
Administrator-side checks completed. The first user login is still unverified.
```

本人としての`kinit asano`は管理者側スクリプトでは実行していない。
次は本人のPCから、対応する秘密鍵と`ssh -t`で接続し、初回パスワード変更の要求を確認する。
この段階の成功だけで、本人のSSH認証や初回変更まで確認できたとは扱わない。

### 初回SSH接続（本人）

本人のPCから接続する。次のプレースホルダーは実際の秘密鍵と接続先に置き換える。

```bash
ssh -t -i /path/to/private-key asano@PUBLIC_IP
```

画面で求められたら、通知された初期パスワード、新しいパスワード、確認用の新しいパスワードを入力する。
文言や再入力の回数はPAMの実設定によって異なる。変更後に切断された場合は同じSSHコマンドで再接続する。
初回は`scp`、SFTP、VS Code Remote SSH、`ssh -N`のトンネルではなく、通常の対話SSHで行う。
管理者が代わりに`kinit asano`を行う手順にはしない。

次の両方を満たすことを実機で確認してから運用開始する。

- 初期パスワードが期限切れの状態では、変更を完了せずに通常のシェルを使えない。
- 変更後に再接続すると、IPAパスワードを入力せず公開鍵だけでログインできる。

公開鍵ログインで期限チェックを回避できてしまった場合は、動作確認を成功とせずSSSD/PAMを調査する。
sudo権限とRDPは、この初回ログインを確認した後で設定・検証する。

### 本人の初回SSHと再接続の確認結果（2026-12-06）

本人から、初回SSHで変更を要求され、変更後に切断され、続くSSH再接続に成功したとの報告を受けた。
画面でも次の流れを確認した。

```text
WARNING: Your password has expired.
You must change your password now and login again!
Changing password for user asano.
Current Password:
New password:
Retype new password:
passwd: all authentication tokens updated successfully.
```

接続は一度終了し、次のSSH接続では`[asano@minos ~]# メインVM：minos

Azure上で常設する個人用メインVMの構成と設定手順を記録する。
利用人数は1人。設定を変更した際は、このREADMEの構成値と作業状況を更新する。

最終更新：2026-12-06

## 目的と役割

- 開発作業用のLinux環境とリモートデスクトップを提供する。
- RHELのIdentity Management（IdM／FreeIPA）でLinuxユーザーを管理する。
- パブリックIPを持たない一時的なLinux・Windows VMへの接続拠点にする。
- Azure Filesを利用して、Linux VM間でホームディレクトリや共用ソフトウェアを共有する。

IPAと統合DNSのインストーラーは成功し、内部サブネット向けのfirewalld設定も完了した。
UTF-8修正後の`check`は成功。IdMサービス、時刻同期、DNS正引き・LDAP SRV・外部転送をローカルで確認済み。
Kerberos管理者認証とIPA CLIの動作も確認済み。別VMからの疎通は確認待ち。
リモートデスクトップと共有ストレージは構築予定。

## 構成

### 確認済みの値と採用方針

| 項目 | 値 | 備考 |
| --- | --- | --- |
| VM名 | `minos` | Azureリソース名 |
| OS | Red Hat Enterprise Linux 8.10（Ootpa） | `/etc/redhat-release`で確認済み |
| RHELの契約方式 | 通常の従量課金（PAYG）を採用 | BYOSでの構築検討から方針変更。Azure側のイメージ・ライセンス属性は未照合 |
| 更新元 | Azure RHUI | `dnf repolist`で確認済み |
| リソースグループ | `rg-weekend` | |
| リージョン | Japan East（`japaneast`） | |
| 仮想ネットワーク | `vnet-japaneast-1` | |
| サブネット | `snet-japaneast-1` | `172.16.0.0/24` |
| プライベートIPv4 | `172.16.0.4` | AzureのNIC側で静的割り当て |
| パブリックIPリソース | `minos-ip` | 実際のアドレスはAzure Portalで確認 |
| NIC | `minos857` | 作成後のリソース一覧で確認 |
| NSG | `minos-nsg` | 受信規則の詳細は別途確認・記録する |
| SSHキーリソース | `minos_key` | ローカルの秘密鍵ファイルとは別のリソース |
| OSの管理ユーザー | `azureadmin` | PCからのSSH接続を確認済み |

### 選定値と今後の確認項目

以下は構築時に選定・検討した値。作成後のAzureリソースの実値と照合してから確定する。

| 項目 | 選定・検討値 |
| --- | --- |
| VMサイズ | `Standard_D2as_v6`（2 vCPU、8 GiBメモリ） |
| CPUアーキテクチャ | x64 |
| 可用性ゾーン | 2 |
| OSディスク | 64 GiB、Standard SSD LRS |
| セキュリティ | Trusted Launch、Secure Boot、vTPM |

### 内部の名前

| 項目 | 採用値 |
| --- | --- |
| 短いホスト名 | `minos` |
| FQDN | `minos.lab.test` |
| IPAのDNSドメイン | `lab.test` |
| Kerberosレルム | `LAB.TEST` |
| 対応するIP | `172.16.0.4` |

`lab.test`は内部の検証環境で使用する。公開DNSへの登録や独自ドメインの購入は行わない。
ホスト名とIPv4の名前解決は、スクリプトの確認処理を通過済み。

## 作業状況

- [x] 旧Ubuntu VMを削除し、新しいminosを作成
- [x] RHEL 8.10であることを確認
- [x] PCからSSH接続
- [x] Azure RHUIのリポジトリ一覧を確認
- [x] OS更新手順を案内し、再起動後の再接続を確認
- [x] プライベートIPを `172.16.0.4` に固定
- [x] 内部ドメインとFQDNを決定
- [ ] 作成後のVMサイズ・ディスク・ライセンス属性を照合
- [x] FQDNとIPv4のhosts設定を確認
- [x] スクリプトで時刻同期などIPAの導入条件を確認
- [x] IPAサーバーと統合DNSのインストーラーが成功
- [x] UTF-8修正後、IdMサービス・時刻同期・ローカルDNSの動作を確認
- [x] `kinit admin`と`ipa user-find`でKerberos管理者認証を確認
- [ ] 逆引き名とIPAのFQDNの整合性を確認
- [ ] DNS構築後、VNet・クライアント側の名前解決を設定
- [x] ホスト側の公開鍵SSH・SSSD期限チェック・ホーム自動作成を設定
- [x] 設定変更後、別ターミナルからazureadminで新しいSSH接続を確認
- [x] 受け取った公開鍵でIPAユーザー`asano`を登録し、管理者側の属性・OSユーザー検索を確認
- [x] 本人の初回SSHで、シェル利用前のパスワード変更を検証
- [x] 変更後のSSH再接続で、IPAパスワードなし・公開鍵のみでログインできることを確認
- [ ] IPAグループ・sudo権限・SSH公開鍵を設定
- [ ] GUIとリモートデスクトップを設定
- [ ] Azure Filesによる共有を構築
- [ ] NSGとOSファイアウォールの最終設定を記録

## Azure側の設定確認

以下は **Azure Cloud ShellのBash** で実行する。minos上でAzure CLIを実行する前提ではない。

```bash
az vm show \
  --resource-group rg-weekend \
  --name minos \
  --query '{name:name,size:hardwareProfile.vmSize,zones:zones,image:storageProfile.imageReference,licenseType:licenseType,osDiskSizeGiB:storageProfile.osDisk.diskSizeGb,osDiskType:storageProfile.osDisk.managedDisk.storageAccountType,security:securityProfile}' \
  --output json
```

この結果で構成表の未確認項目を更新する。
イメージのofferや `licenseType` を照合し、採用したPAYG方針と実設定が一致していることを確認する。

### プライベートIPの固定

Azure Portalで次の順に開く。

1. 仮想マシン `minos` → ネットワーク設定
2. NIC `minos857` → IP構成
3. 対象のIP構成（通常は `ipconfig1`）
4. プライベートIPの割り当てを「静的」にし、`172.16.0.4` を指定して保存

RHEL内のNIC設定はDHCPのままにする。Azure側で予約したIPをDHCP経由で受け取る。

## Bashスクリプトでのセットアップ

[setup-minos.sh](setup-minos.sh)に、ホスト名設定からIPA・統合DNSの構築と確認までをまとめている。
minosでIPAインストーラーの成功とfirewalld設定を確認済み。UTF-8修正後の`check`も成功。
GUI、Azure Files、Azureの課金設定、NSG、VNetのDNS参照先はこのスクリプトでは変更しない。

### 取得と実行

minosのSSHターミナルで取得する。Azure Cloud Shellでは実行しない。

```bash
mkdir -p ~/azure-setting/main-vm
cd ~/azure-setting/main-vm
curl -fLo setup-minos.sh \
  https://raw.githubusercontent.com/purelife8/azure-setting/main/main-vm/setup-minos.sh
```

内容を確認し、順番に実行する。実行権限の付与は不要。

```bash
# ホスト名、/etc/hosts、cloud-initによる設定維持
sudo bash setup-minos.sh hostname

# IPA・統合DNSを対話形式で導入
sudo bash setup-minos.sh ipa

# 導入後のローカル動作確認
sudo bash setup-minos.sh check
```

引数なし、または`--help`ではヘルプだけを表示し、設定を変更しない。

### 各段階の処理

| 段階 | 処理 |
| --- | --- |
| `hostname` | RHEL 8.10・x64・IPを確認し、既存ファイルをバックアップ。FQDNとhostsを設定し、cloud-initによる上書きを防止 |
| `ipa` | `idm:DL1`の有効化、`dnf distro-sync`、DNSプロファイルと必要パッケージの導入、chrony同期確認、IPAインストーラー起動、firewalld設定、ローカル確認 |
| `check` | ホスト名、IdMサービス、時刻同期状態、DNSのA・LDAP SRV・外部転送を確認し、逆引き結果を表示 |

ホスト名設定前のファイルは`/var/backups/minos-setup/<UTC時刻>/`に保存する。
既存のlocalhost・無関係なホストのエントリを残し、minosの旧エントリを整理する。
cloud-initがある場合は`/etc/cloud/cloud.cfg.d/99-minos-hostname.cfg`でホスト名とhostsの維持を設定する。

IPAの段階では以下の構成を使用する。

- ホスト名：`minos.lab.test`、ドメイン：`lab.test`、レルム：`LAB.TEST`
- サーバーIP：`172.16.0.4`
- DNS転送先：Azure提供DNSの`168.63.129.16`
- CA：IPAの内蔵CA、逆引きゾーン：インストーラーで自動検出
- DNSSEC検証：この検証環境では無効
- 時刻同期：既存のchrony設定を維持し、同期確認後にIPAへ`--no-ntp`を指定

Directory ManagerとIPAの`admin`のパスワードはインストーラーの入力欄で設定する。
両者は別アカウントであり、`azureadmin`とも別。パスワードはスクリプトに埋め込まない。
インストーラーの確認画面では、ドメイン・IP・転送先を確認して進める。
`ipa`の処理はパッケージ更新も行うため、完了まで時間がかかる場合がある。

### ファイアウォールと導入後の作業

firewalldが停止している場合は標準SSHサービス（TCP 22）を許可してから有効にする。
IPAとDNSは、NICの所属ゾーンに送信元`172.16.0.0/24`のrich ruleを追加する。
既存のfirewalldルールは削除せず、再読み込みも行わない。既存ルールの監査・整理は別途行う。

NSGでも内部クライアントから次の通信が可能であることを確認する。

| 送信元 | プロトコル | minos宛てのポート |
| --- | --- | --- |
| `172.16.0.0/24` | TCP | 53、80、88、389、443、464、636 |
| `172.16.0.0/24` | UDP | 53、88、464 |

スクリプトの`check`はローカル確認であり、別VMからの到達性を保証するものではない。
構築後は別VMから`172.16.0.4`へのDNS照会などを検証し、その後VNetや各クライアントのDNS参照先を変更する。
インストーラーがminos自身のリゾルバーを設定する場合があるため、OS側のDNS設定も確認する。

導入成功後、minosでIPA管理者としての認証を確認する。

```bash
kinit admin
ipa user-find
kdestroy
```

ホスト名段階はIPA導入前なら再実行できる。既存の`/etc/ipa/default.conf`を検出した場合、
`hostname`と`ipa`は停止し、既存環境を自動で変更・再インストールしない。
導入途中に失敗した場合も自動アンインストールは行わない。
`/var/log/ipaserver-install.log`とエラーを確認してから復旧する。

### 導入後のUTF-8エラーからの再開

2026-12-06、IPAインストーラーは成功したが、続く`ipactl status`で次のエラーが発生した。

```text
SystemEncodingError: System encoding must be UTF-8, 'ascii' is not supported.
```

原因は旧スクリプトの`export LC_ALL=C`。`export LC_ALL=C.UTF-8`に修正した。
**IPAの再インストールは不要。** 保存済みのスクリプトを最新版に更新し、`check`だけを実行する。
`git clone`済みなら`git pull --ff-only`で更新する。curlで取得した場合は以下を使用する。

```bash
curl -fLo setup-minos.sh \
  https://raw.githubusercontent.com/purelife8/azure-setting/main/main-vm/setup-minos.sh
sudo bash setup-minos.sh check
```

一時的にサービス状態だけ確認する場合は、次のコマンドを使用する。

```bash
sudo env LC_ALL=C.UTF-8 ipactl status
```

IPAのCLIもUTF-8環境で使用する。通常のSSHシェルが非UTF-8の場合は、現在のセッションで次を実行する。

```bash
export LC_ALL=C.UTF-8
kinit admin
ipa user-find
```

`getent hosts`に表示される`fe80::...`はIPv6のリンクローカルアドレスであり、上記の文字コードエラーとは別。
スクリプトは`getent ahostsv4`で`172.16.0.4`に解決することを別途確認している。

### minosでのローカル確認結果（2026-12-06）

`sudo bash setup-minos.sh check`が`Local checks passed.`で完了した。

| 確認項目 | 結果 |
| --- | --- |
| ホスト名とIPv4の名前解決 | `minos.lab.test`、`172.16.0.4`の検証を通過 |
| IdMサービス | Directory Server、Kerberos、DNS、HTTP、CAなど、表示された全サービスが`RUNNING` |
| 時刻同期 | chronyの`Leap status: Normal`、同期判定も成功 |
| DNS正引き | `172.16.0.4`宛てのUDP/TCP両方のAレコード確認が成功 |
| LDAP SRVレコード | `_ldap._tcp.lab.test`の確認が成功 |
| 外部DNS転送 | 外部ホストのAレコードを取得できた |
| 逆引きの表示 | `minos.internal.cloudapp.net.` |

逆引きはAzure側の名前を返しており、IPAのFQDN`minos.lab.test`とは異なる。
インストール画面は既存PTRを検出して`No reverse zone`を選択していた。
現在の`check`は逆引き結果の表示だけを行うため、この成功で正引き・逆引きの一致まで確認できたとは扱わない。
IPA側の逆引きゾーンを用意するかは、クライアント設定を進める際に検討する。

次に、minosの通常のSSHユーザーで管理者認証を確認する。`sudo`は付けない。

```bash
export LC_ALL=C.UTF-8
kinit admin
klist
ipa user-find
```

`kinit`ではIPAの`admin`パスワードを入力する。Directory Managerや`azureadmin`のパスワードとは別。
`klist`の`Default principal`が`admin@LAB.TEST`であることと、`ipa user-find`の成功を確認する。

### IPA管理者認証の確認結果（2026-12-06）

通常のSSHユーザー`azureadmin`で、`sudo`を付けずに次を実行し、成功した。

```bash
export LC_ALL=C.UTF-8
kinit admin
klist
ipa user-find
```

- `klist`の`Default principal`：`admin@LAB.TEST`
- Kerberosチケットキャッシュ：`KCM:1000`
- 取得したTGTのサービスプリンシパル：`krbtgt/LAB.TEST@LAB.TEST`
- `ipa user-find`：`1 user matched`、`admin`を取得
- `admin`の`Account disabled`：`False`

管理者認証の確認時点ではIPA登録ユーザーは初期管理者`admin`のみだった。その後`asano`を登録した。
`azureadmin`はOSのローカル管理ユーザーであり、このIPAユーザー一覧とは別に管理する。
その後、普段使うIPAユーザー`asano`と公開鍵を登録し、SSHでの初回変更と再接続を確認した。
sudo権限とGUIログインは今後設定・検証する。

### 検証範囲

Bash構文、ヘルプ・引数の処理、hosts整形のフィクスチャ検証を実施。
minosではパッケージ導入・IdMインストーラーの成功・firewalld設定・UTF-8修正後のローカルチェック成功を確認済み。
Kerberos管理者認証とIPA CLIも確認済み。別VMからの通信は確認待ち。

## OSの初期設定

以下は **minosにSSH接続したターミナル** で実行する。

### OSと更新元の確認

```bash
cat /etc/redhat-release
sudo subscription-manager identity
sudo dnf repolist
```

確認時のOS表示：

```text
Red Hat Enterprise Linux release 8.10 (Ootpa)
```

更新元には以下のRHUIリポジトリが表示された。

- `ansible-2-for-rhel-8-x86_64-rhui-rpms`
- `codeready-builder-for-rhel-8-x86_64-rhui-rpms`
- `rhel-8-for-x86_64-appstream-rhui-rpms`
- `rhel-8-for-x86_64-baseos-rhui-rpms`
- `rhel-8-for-x86_64-supplementary-rhui-rpms`
- `rhui-microsoft-azure-rhel8`

`subscription-manager identity`では未登録と表示された。
PAYGでAzure RHUIを使う場合、パッケージ更新のために個人のRed Hatサブスクリプションを登録する必要はない。

RHELのソフトウェア料金はAzureの従量課金に含める方針とする。
VM・ディスク・パブリックIPなどの料金は別途発生する。
RHUIの存在やSubscription Managerの登録状態だけで、Azure側の課金設定を判定しない。

### パッケージ更新と再起動

```bash
sudo dnf upgrade --refresh -y
```

更新が正常に完了したら再起動する。

```bash
sudo reboot
```

SSH接続はいったん切れる。起動を待ってPCから再接続する。
再起動後のSSH再接続は確認済み。

### ホスト名の設定（実施済みの手順）

```bash
sudo hostnamectl set-hostname minos.lab.test
```

`/etc/hosts`を編集する。

```bash
sudo vi /etc/hosts
```

既存のlocalhostの行を残し、その下に次のエントリを設定する。

```text
172.16.0.4 minos.lab.test minos
```

- 既存のminosのエントリがあれば修正し、重複させない。
- `127.0.0.1`や`::1`のエントリにminosの名前を割り当てない。
- FQDNを短いホスト名より前に記載する。

確認コマンド：

```bash
hostnamectl --static
hostname -f
getent hosts minos.lab.test
```

期待する出力：

```text
minos.lab.test
minos.lab.test
172.16.0.4  minos.lab.test minos
```

これはminos自身のローカルな名前解決の設定であり、ほかのVM向けのDNS設定は別途必要。

## 公開鍵SSHと初回パスワード変更

採用する登録フローは次のとおり。minosでホスト設定スクリプトの適用は成功した。
別ターミナルからazureadminの新しいSSH接続も確認済み。
**本人の初回SSHでの強制変更、変更成功後の切断、公開鍵による再接続をminos上で確認済み。**
Bash構文、管理者側処理のモック検証（本人として認証しないことを含む）、設定ファイルの再適用・既存設定維持をローカルで検証済み。

1. 登録希望者が手元でSSH鍵を作成し、管理者へ**公開鍵だけ**を渡す。
2. 管理者が公開鍵をIPAへ登録し、ユーザーと初期パスワードを作成する。
3. 作成後、管理者がログイン名・接続先・初期パスワードを本人へ個別に通知する。
4. 本人が秘密鍵を使って、対話端末付きのSSHで初回接続する。
5. 公開鍵の確認後、初期パスワードの入力と新しいパスワードへの変更を必須にする。
6. 変更後は公開鍵でSSH接続し、設定したパスワードはRDPなどで使用する。

管理者は本人に代わって`kinit asano`を実行しない。実行すると通知前に初回変更の要求を消費してしまう。
初期パスワードを作成するのはIPA管理者とし、Directory Managerによる直接のパスワード設定は使用しない。

### SSHホスト側の設定（管理者、初回のみ）

IPAの初期パスワード期限切れだけでは、公開鍵SSHで変更が必ず強制されるとは限らない。
SSSD 2.9以降のIPAアクセス設定を利用し、鍵認証後もパスワード期限をチェックする。

```ini
[domain/lab.test]
ipa_access_order = expire,pwd_expire_policy_renew
ldap_pwd_policy = mit_kerberos
```

`access_provider=ipa`を維持し、IPAのHBACを引き続き使用する。
この設定は初回だけでなく、通常のパスワード有効期限切れにも適用される。
将来のLinuxクライアントにも、同じ期限チェックとPAM設定が必要。

[configure-ssh-onboarding.sh](configure-ssh-onboarding.sh)はminos専用のホスト設定スクリプト。
SSSD 2.9以上・authselectのsssdプロファイル・IPA構成を確認し、以下を設定する。

- SSH認証は公開鍵のみ。PAMのアカウント検査とパスワード変更処理は有効にする。
- IPAからの公開鍵取得に`sss_ssh_authorizedkeys`を使う。既存のローカルauthorized_keysも維持する。
- SSSDで`expire,pwd_expire_policy_renew`を有効にする。
- oddjobとauthselectのホーム自動作成を有効にする。
- SSH/SSSDの設定ファイルをバックアップし、構文と有効設定を検証してサービスへ反映する。

**現在のazureadminのSSH接続を開いたまま**、minos上で実行する。

```bash
curl -fLo configure-ssh-onboarding.sh \
  https://raw.githubusercontent.com/purelife8/azure-setting/main/main-vm/configure-ssh-onboarding.sh
sudo bash configure-ssh-onboarding.sh apply
```

適用後、まず別のターミナルからazureadminで新しくSSH接続できることを確認する。
その後asanoの初回接続を検証する。元の管理者接続は検証完了まで閉じない。
SSSDやPAMの実設定によっては調整が必要なため、設定チェックの成功だけで初回強制変更の実機検証済みとは扱わない。

SSH/SSSDファイルは`/var/backups/minos-ssh-onboarding/run.XXXXXXXX/`へ保存する。
適用中のコマンドエラーでは該当ファイルを戻す。パッケージ追加とホーム自動作成機能は自動で取り消さない。

### ホスト設定の適用結果（2026-12-06）

minosで`sudo bash configure-ssh-onboarding.sh apply`が`Configuration applied.`まで完了した。

| 確認項目 | 実行結果 |
| --- | --- |
| SSSD | `sssd-tools` 2.9.4、導入済み |
| ホーム作成用パッケージ | `oddjob-mkhomedir`導入済み |
| SSSD設定検証 | 適用前・適用後ともvalidatorの指摘0件 |
| SSSD追加設定 | `/etc/sssd/conf.d/99-minos-onboarding.conf`を読み込み |
| SSH公開鍵認証 | `pubkeyauthentication yes`、`authenticationmethods publickey` |
| SSHパスワード認証 | `passwordauthentication no` |
| PAM | `usepam yes` |
| IPA公開鍵取得 | `/usr/bin/sss_ssh_authorizedkeys %u`、実行ユーザー`nobody` |
| ホーム自動作成 | authselectの`with-mkhomedir`を設定し、oddjobd起動処理も完了 |
| サービス反映 | SSSD再起動とsshd再読み込みを含む処理が正常終了 |

ここまでで確認できたのは設定の適用と有効設定の検査。
設定変更後、別ターミナルからazureadminの新しいSSH接続に成功した。
その後、asanoの初回変更強制と、変更後の公開鍵での再接続にも成功した（下記の本人確認結果を参照）。

### IPAユーザーasanoの作成（管理者）

ログイン名は`asano`。管理者側スクリプトが`Administrator-side checks completed.`まで完了し、IPA属性とOSのユーザー検索を確認済み。
本人の初回SSH接続・パスワード変更・変更後の再接続も確認済み。

| 項目 | 設定値 |
| --- | --- |
| IPAログイン名 | `asano` |
| 表示名 | `Hiroyoshi Asano` |
| Kerberosプリンシパル | `asano@LAB.TEST` |
| ホームディレクトリ | `/home/asano` |
| ログインシェル | `/bin/bash` |

受け取った公開鍵をminos上の`~/asano.pub`などに置く。秘密鍵は受け取らない。
今回の1人用環境で、同じPCから同じVMに接続する既存のazureadmin用の鍵をasanoにも使う場合は、
minos上のazureadminの公開鍵を次のように作業用ファイルへコピーできる。

```bash
cp ~/.ssh/authorized_keys ~/asano.pub
```

この例はauthorized_keysにオプションなしの公開鍵が1つだけある場合を想定する。
`create-asano.sh`が公開鍵の形式・件数を検査し、複数行や不適切な形式なら作成前に停止する。
別の鍵を使う場合は、本人から受け取ったその公開鍵を`~/asano.pub`に置く。
秘密鍵は本人のPCに保持する。
管理者の通常のSSHセッションで`sudo`を付けずに実行する。

```bash
curl -fLo create-asano.sh \
  https://raw.githubusercontent.com/purelife8/azure-setting/main/main-vm/create-asano.sh
bash create-asano.sh create ~/asano.pub
```

IPAのadminパスワードで認証し、asanoの初期パスワードを設定する（確認で2回）。
スクリプトは公開鍵の形式とフィンガープリントを確認してから登録し、初期パスワードをファイルやGitへ保存しない。
最後にIPA属性と`id asano`を確認する。**本人としてのパスワード認証や変更は行わない。**
管理者の初期パスワード通知は手動で行う。

管理者側でユーザー属性を確認し直す場合：

```bash
bash create-asano.sh check
```

既存のasanoへ公開鍵だけを追加する場合（既存キーとパスワードは維持する）：

```bash
bash create-asano.sh add-key ~/asano.pub
```

すでに旧スクリプトで初期パスワードを変更済みで、初回変更の流れを改めて検証する場合は、
管理者が意図して初期パスワードを再設定し、本人へ通知する。

```bash
export LC_ALL=C.UTF-8
kinit admin
ipa passwd asano
```

`create`は同名ユーザーがあると停止し、自動でパスワードをリセットしない。

### asanoの管理者側登録結果（2026-12-06）

公開鍵ファイルの受け取り場所は`/home/azureadmin/asano.pub`。
管理者側のスクリプトが以下のメッセージを表示して正常に終了した。

```text
Administrator-side checks completed. The first user login is still unverified.
```

本人としての`kinit asano`は管理者側スクリプトでは実行していない。
次は本人のPCから、対応する秘密鍵と`ssh -t`で接続し、初回パスワード変更の要求を確認する。
この段階の成功だけで、本人のSSH認証や初回変更まで確認できたとは扱わない。

### 初回SSH接続（本人）

本人のPCから接続する。次のプレースホルダーは実際の秘密鍵と接続先に置き換える。

```bash
ssh -t -i /path/to/private-key asano@PUBLIC_IP
```

画面で求められたら、通知された初期パスワード、新しいパスワード、確認用の新しいパスワードを入力する。
文言や再入力の回数はPAMの実設定によって異なる。変更後に切断された場合は同じSSHコマンドで再接続する。
初回は`scp`、SFTP、VS Code Remote SSH、`ssh -N`のトンネルではなく、通常の対話SSHで行う。
管理者が代わりに`kinit asano`を行う手順にはしない。

次の両方を満たすことを実機で確認してから運用開始する。

- 初期パスワードが期限切れの状態では、変更を完了せずに通常のシェルを使えない。
- 変更後に再接続すると、IPAパスワードを入力せず公開鍵だけでログインできる。

公開鍵ログインで期限チェックを回避できてしまった場合は、動作確認を成功とせずSSSD/PAMを調査する。
sudo権限とRDPは、この初回ログインを確認した後で設定・検証する。

のシェルに到達した。
これにより、公開鍵受付 → 管理者による初期パスワード設定 → 本人の初回SSHでの強制変更 → 再接続、という登録フローを実機確認済みとする。

## asanoのsudo（本人のパスワードで認証、権限拒否を調査中）

[configure-asano-sudo.sh](configure-asano-sudo.sh)でIPAのsudoルールを作成する。
スクリプトを実行したとの報告はあるが、asanoからのsudoは次の権限エラーで失敗した。
IPA側ルールの実値と、minosのNSS・SSSD sudo連携を照合して原因を調査する。sudo成功は未確認。

```text
[sudo] password for asano:
asano is not allowed to run sudo on minos. This incident will be reported.
```

この表示はsudo権限の判定での拒否を示す。ルール作成スクリプトの完了・ルール内容・クライアントの参照設定を確認し、パスワードの再設定で解決したとは扱わない。

| 項目 | 設定値 |
| --- | --- |
| ルール名 | `minos-asano-admin` |
| 対象ユーザー | `asano`のみ |
| 対象ホスト | `minos.lab.test`のみ |
| 許可コマンド | すべて |
| 実行先ユーザー・グループ | すべて |
| sudoオプション | `authenticate`（本人のパスワードで認証） |

SSHは引き続き公開鍵のみで認証し、sudo実行時は本人のIPAパスワードで認証する。
minos上のOS管理者権限を与える設定。ほかのクライアントVMは、このルールの対象に含めない。
IPAの標準クライアント設定によるSSSDのsudo連携を使用し、ローカルsudoersへの同じルールの重複登録は行わない。

管理者のazureadmin側のSSHターミナルで、`sudo`を付けずに実行する。

```bash
curl -fLo configure-asano-sudo.sh \
  https://raw.githubusercontent.com/purelife8/azure-setting/main/main-vm/configure-asano-sudo.sh
bash configure-asano-sudo.sh apply
```

IPAのadminパスワードで認証する。ユーザーとホストを確認し、ルール・オプション・ホストを設定してから、最後にasanoを関連付ける。
同名ルールがすでにある場合は自動で上書きしない。途中で停止した場合は、次の確認コマンドで状態を調べてから不足項目を補う。

```bash
bash configure-asano-sudo.sh check
```

asano側のSSHターミナルで、キャッシュされたsudo認証に頼らず確認する。

```bash
sudo -k
sudo whoami
```

`[sudo] password for asano:`のように本人のパスワードを求められ、初回SSHで設定したIPAパスワードを入力して`root`が表示されれば成功。
IPA管理者adminやDirectory Managerのパスワードは使用しない。以後は通常のsudoの認証キャッシュが使われる場合がある。
ルール表示だけではクライアントでの適用を確認したとは扱わない。
失敗した場合はsudoのエラーと、管理者側でのSSSD・NSS sudo設定を確認する。
SSSDのルールキャッシュが残る場合は、管理者側で`sudo sss_cache -R`と`sudo systemctl restart sssd`を実行してから再確認する。

## 今後の構築方針

### IPAとDNS

RHEL IdM／FreeIPAと統合DNSのインストールは完了した。
IdMサービス、DNSのローカルチェック、Kerberos管理者認証、IPA CLIの動作は確認済み。
普段使うユーザー`asano`のSSH接続まで確認済み。次にsudo権限とGUIを設定し、クライアント構成を進める。

VNetのDNS参照先をminosに変更する作業は、IPAのDNSが起動し、名前解決を検証してから行う。
IPAやDNSの受信許可は必要な内部ネットワークを対象に設定する。

### リモートデスクトップ

minosにGUI環境を導入する予定。デスクトップ環境と接続方式の詳細は今後確定する。
RDPを利用する場合は、PCからのSSHトンネルを経由する構成を候補とする。

### 一時VM

開発・動作確認用のLinux・Windows VMは必要時に作成する。
パブリックIPは付けず、minosを経由してアクセスする方針。
LinuxはIPAでのユーザー管理を予定し、Windowsの認証方法は別途決定する。

### 共有ストレージ

Azure Filesを使って`/home`と共用ソフトウェアを共有する予定。
プロトコル、容量、マウント先、UID/GID、アクセス権は構築時に確定する。
`/opt`全体を置き換えるか、`/opt/shared`などに限定するかも、その際に決定する。

## 記録の取り扱い

秘密鍵、パスワード、ストレージのアクセスキー、SASトークンはコミットしない。
公開用の接続例にはプレースホルダーを使い、Azureの出力を保存する際も内容を確認する。

## 参考資料

- [FreeIPAクライアントのsudo連携](https://www.freeipa.org/page/Client)

- [SSSD 2.9.0の変更点（ipa_access_order）](https://sssd.io/release-notes/sssd-2.9.0.html)
- [SSSD公式：sssd-ipaのオプション](https://github.com/SSSD/sssd/blob/master/src/man/sssd-ipa.5.xml)

- [Azure NICのIPアドレス設定](https://learn.microsoft.com/en-us/azure/virtual-network/ip-services/virtual-network-network-interface-addresses)
- [AzureのRed Hat Update Infrastructure（RHUI）](https://learn.microsoft.com/ja-jp/azure/virtual-machines/workloads/redhat/redhat-rhui)
- [RHEL 8 Identity Managementのインストール](https://docs.redhat.com/en/documentation/red_hat_enterprise_linux/8/html-single/installing_identity_management/index)
