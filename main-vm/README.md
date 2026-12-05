# メインVM：minos

Azure上で常設する個人用メインVMの構成と設定手順を記録する。
利用人数は1人。設定を変更した際は、このREADMEの構成値と作業状況を更新する。

最終更新：2026-12-05

## 目的と役割

- 開発作業用のLinux環境とリモートデスクトップを提供する。
- RHELのIdentity Management（IdM／FreeIPA）でLinuxユーザーを管理する。
- パブリックIPを持たない一時的なLinux・Windows VMへの接続拠点にする。
- Azure Filesを利用して、Linux VM間でホームディレクトリや共用ソフトウェアを共有する。

IPA、リモートデスクトップ、共有ストレージは構築予定。現時点で稼働確認が済んでいるのはOSとSSH接続まで。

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
名前の採用は決定済みだが、ホスト名・hostsファイルの設定結果は確認待ち。

## 作業状況

- [x] 旧Ubuntu VMを削除し、新しいminosを作成
- [x] RHEL 8.10であることを確認
- [x] PCからSSH接続
- [x] Azure RHUIのリポジトリ一覧を確認
- [x] OS更新手順を案内し、再起動後の再接続を確認
- [x] プライベートIPを `172.16.0.4` に固定
- [x] 内部ドメインとFQDNを決定
- [ ] 作成後のVMサイズ・ディスク・ライセンス属性を照合
- [ ] FQDNとhostsファイルの設定結果を確認
- [ ] 時刻同期などIPAの導入条件を確認
- [ ] IPAサーバーと統合DNSを構築
- [ ] DNS構築後、VNet・クライアント側の名前解決を設定
- [ ] IPAユーザー・グループ・sudo権限・SSH公開鍵を設定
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

### ホスト名の設定（結果確認待ち）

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

## 今後の構築方針

### IPAとDNS

RHEL IdM／FreeIPAでLinuxユーザーを管理し、統合DNSで`lab.test`を管理する予定。
時刻同期、名前解決、必要なポートを確認してからインストールする。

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

- [Azure NICのIPアドレス設定](https://learn.microsoft.com/en-us/azure/virtual-network/ip-services/virtual-network-network-interface-addresses)
- [AzureのRed Hat Update Infrastructure（RHUI）](https://learn.microsoft.com/ja-jp/azure/virtual-machines/workloads/redhat/redhat-rhui)
- [RHEL 8 Identity Managementのインストール](https://docs.redhat.com/en/documentation/red_hat_enterprise_linux/8/html-single/installing_identity_management/index)
