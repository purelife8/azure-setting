# minos の作成・再作成手順

記録日：2026-12-12

Azure PortalでRHEL 9.8（BYOS）のVM「minos」を作成する手順。
旧RHEL 8.10環境は、設定がほとんどなかったため、OSのアップグレードではなくVMを再作成した。

以下の設定値は作成時の画面で確認したもの。イメージの提供状況やPortalの表示は変更されることがある。

## 関連手順

- [IdMサーバー導入](idm-server.md)：統合DNS・統合CAの構成、Azure VNetのDNS設定、導入後の確認。
- [Azure Filesの構築と自動マウント](azure-files.md)：NFS共有、管理者ホームの移行、IdM automount、起動時のDNS対策。
- [IdMユーザー作成・共有ホーム・SSH公開鍵](idm-users.md)：`asano` の作成、ホームの初期化、パスワード変更と鍵認証。

## 1. 構成

| 項目 | 設定 |
|---|---|
| リソースグループ | `rg-weekend` |
| VM名 | `minos` |
| リージョン | Japan East |
| 可用性ゾーン | ゾーン2 |
| セキュリティの種類 | トラステッド起動の仮想マシン |
| イメージ | Red Hat Enterprise Linux 9_8 (BYOS) - x64 Gen2 |
| アーキテクチャ | x64 |
| サイズ | `Standard_D2as_v6`（2 vCPU、8 GiB） |
| Azure Spot | 使用しない |
| 仮想ネットワーク | `vnet-japaneast-1` |
| サブネット | `snet-japaneast-1`（`172.16.0.0/24`） |
| パブリックIPリソース | 既存の `minos-ip` を再利用 |
| 認証 | SSH公開鍵 |
| Azureに保存したSSH公開鍵 | `minos_key` |
| 管理者ユーザー名 | 作成時に指定。既存の接続設定を使う場合はそのユーザー名に合わせる |
| 受信ポート | SSH（TCP 22） |

管理者ユーザー名は旧VMでは `azureadmin`、新規作成画面の初期表示では `azureuser` だった。
本書のSSH設定例は `azureadmin` を使用するため、実際に作成したユーザー名に置き換える。

IPアドレスの実際の値は `minos-ip` の［概要］で確認する。
OSディスクの種類・容量は作成画面の［ディスク］で確認する。

## 2. 作成前の準備

- Azureで使用できる対象のRed Hatサブスクリプションを用意し、Red Hat Cloud AccessにAzureサブスクリプションを登録する。
- `minos_key` に対応する秘密鍵を接続元PCに用意する。Azureに保存された公開鍵だけではSSH接続できない。
- 同じリソースグループに既存の `minos` がある場合は、先に「4. 同じ名前・パブリックIPで再作成する」を実施する。

この手順は最初からBYOSイメージを使う。通常のPAYGイメージをAzureハイブリッド特典でBYOSへ変更する方法とは区別する。

## 3. 新規VMを作成する

### 3.1. 基本情報

1. Azure Portalで［仮想マシン］→［作成］を開く。
2. 使用するサブスクリプションと `rg-weekend` を選ぶ。
3. VM名を `minos`、リージョンをJapan East、可用性ゾーンをゾーン2にする。
4. イメージでRed Hat公式の **RHEL 9.8（BYOS）、x64 Gen2** を選ぶ。候補にない場合は［すべてのイメージを表示］からMarketplaceのBYOSプランを確認する。
5. サイズを `Standard_D2as_v6` にする。
6. SSH公開鍵認証を選び、管理者ユーザー名を指定する。
7. ［SSH公開キーのソース］を［Azureに格納されている既存のキーを使用する］とし、`minos_key` を選ぶ。

BYOSイメージ自体にはAzureのRHEL従量課金ソフトウェア料金が付かない。
このイメージを選んだ場合、ライセンス欄の［既存のRed Hat Enterprise Linuxサブスクリプションを使用］を未選択にしても、それだけでPAYG版になるわけではない。
対象のRed Hatサブスクリプションを保有する前提は変わらない。

### 3.2. ディスクとネットワーク

1. ［ディスク］で新規OSディスクの種類・容量を確認する。RHEL 9環境を作るため、旧RHEL 8のOSディスクは接続しない。
2. ［ネットワーク］で次を指定する。

| 項目 | 設定 |
|---|---|
| 仮想ネットワーク | `vnet-japaneast-1` |
| サブネット | `snet-japaneast-1` |
| パブリックIP | `minos-ip` |
| NICネットワークセキュリティグループ | 基本 |
| パブリック受信ポート | 選択したポートを許可する |
| 受信ポート | SSH（22） |

SSHを特定の接続元だけに許可する場合は、NSGの送信元IPを設定する。
既存のNSGルールは、新しいNICに自動で引き継がれると考えず、作成後にも確認する。

### 3.3. 作成

1. ［確認および作成］でVM名、イメージのBYOS表記、管理者ユーザー名、パブリックIP、ディスクと見積もりを確認する。
2. 検証が成功したら作成する。
3. デプロイ完了後、VMの［概要］でOS、パブリックIPとプライベートIPを確認する。

新しいNICはVM作成時に自動作成される。先に手動で作る必要はない。

## 4. 同じ名前・パブリックIPで再作成する

同じリソースグループ内に同名のVMを同時に作成することはできない。
`rg-weekend` を残し、旧VMを削除してから同名で新規作成する。

### 4.1. 旧VMの削除

1. 旧VMに必要なファイルがあれば退避する。復旧できる状態を残したい場合はバックアップまたはスナップショットを取得する。
2. 旧VMの［削除］を開き、関連リソースの削除対象を確認する。

| リソース | 扱い |
|---|---|
| 旧VM `minos` | 削除 |
| 旧OSディスク | 中のデータが不要なら削除。削除するとファイルも失われる |
| 旧NIC（今回の名前：`minos857`） | 不要なら削除。残した場合は下記の関連付け解除を行う |
| パブリックIP `minos-ip` | **残す** |
| 仮想ネットワーク・サブネット | 残す |

3. 通常の削除を行う。強制削除は今回使用していない。

削除時の既定値には依存せず、特に `minos-ip` が削除対象に入っていないことを確認する。
新しいVMにも同じ名前 `minos` を指定する。

### 4.2. 旧NICを残した場合

1. `rg-weekend` →旧NIC→［IP構成］→［ipconfig1］を開く。
2. パブリックIP `minos-ip` の関連付けを解除して保存する。
3. IP構成一覧のパブリックIP欄が「－」になったことを確認する。

パブリックIPの関連付け解除と、パブリックIPリソースの削除は異なる。ここではリソースを残す。

### 4.3. 今回発生した「既存のIPを選べない」事例

VM作成画面のパブリックIP候補に［なし］と［新規］しか表示されなかった。
旧NIC `minos857` から `minos-ip` を関連付け解除した後も変化はなく、**不要な旧NICを削除すると、既存の `minos-ip` を選択できた**。

これは今回の環境で確認できた事例であり、旧NICの削除が常に必須という意味ではない。
表示されない原因が同じとは限らないため、次を確認する。

- `minos-ip` が残っており、他のNIC等に関連付いていないか。
- Azureサブスクリプション、リージョン、IPのSKUやゾーン設定が新VMに適合するか。
- 作成画面を開き直しても変化がないか。
- プレビュー版の作成画面なら、画面上部の案内から従来の画面へ切り替えて選択できるか。

旧NICを削除する場合は、既に旧VMが削除されていて、対象NICが不要であることを確認する。

### 4.4. 作成後にパブリックIPを割り当てる方法

作成画面で選べない場合は、以下の方法も使える。

1. パブリックIPを［なし］にしてVMを作成する。
2. 作成したVMの［ネットワーク設定］から、新しいNICを開く。
3. ［IP構成］→［ipconfig1］でパブリックIPの関連付けを有効にする。
4. `minos-ip` を選んで保存する。
5. 割り当て完了後にSSH接続する。

プライベートIPは別途割り当てられる。内部IPを固定して使う場合は、新しいNICで割り当て方法と値を確認する。

## 5. SSH接続

WindowsのOpenSSHで、手元の秘密鍵と作成時のユーザー名を指定する。

```powershell
ssh -i "$HOME/.ssh/minos_key.pem" azureadmin@<PUBLIC_IP>
```

`<PUBLIC_IP>` は `minos-ip` の実際のIPアドレスに、秘密鍵のパスとユーザー名は自分の設定に置き換える。

毎回の入力を省く場合は、接続元PCの `~/.ssh/config` に設定する。

```sshconfig
Host minos-admin
    HostName <PUBLIC_IP>
    User azureadmin
    IdentityFile ~/.ssh/minos_key.pem
```

```powershell
ssh minos-admin
```

`minos-admin` はPC側の接続用の別名であり、AzureのVM名やLinuxのユーザー名ではない。

### 同じIPで作り直した後のホスト鍵警告

再作成後、次の警告が出た。

```text
WARNING: REMOTE HOST IDENTIFICATION HAS CHANGED!
Host key verification failed.
```

新しいVMではホスト鍵が変わる。ホスト鍵はユーザー認証用の `minos_key` とは別の鍵である。

1. Azure Portalの新しい `minos` →［実行コマンド］→［RunShellScript］で、新VMのED25519ホスト鍵の指紋を確認する。

   ```bash
   ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub
   ```

2. SSH警告に出ているED25519の `SHA256:...` と一致することを確認する。
3. 一致したら、接続元PCのPowerShellで、警告に示された接続先の古い記録を削除する。

   ```powershell
   $minosIp = "<PUBLIC_IP>"
   ssh-keygen -R $minosIp
   ssh minos-admin
   ```

4. 新しい鍵の確認でも同じ指紋であることを確認し、`yes` と入力する。

`<PUBLIC_IP>` は実際のIPに置き換える。ホスト名で警告される場合は、そのホスト名の記録を削除する。
SSH設定で独自の `UserKnownHostsFile` を指定している場合は、`ssh-keygen -R` に `-f` でそのファイルを指定する。
通常、`known_hosts` 全体を削除する必要はない。

## 6. 作成後の確認

SSH接続できたら、OSとホスト名を確認する。

```bash
cat /etc/redhat-release
hostnamectl --static
```

Red Hatへの登録と更新元も確認する。

```bash
sudo subscription-manager identity
sudo dnf repolist
```

登録状況と使用する更新元に応じて、契約に対応した設定を行う。
Red Hatから直接更新を受ける場合は、Red Hat Subscription Managerで登録する。
BYOSイメージを作成できたことと、ゲストOS内の登録・更新設定が完了したことは分けて確認する。

### Azure側のイメージ・ライセンス確認

以下はVM内のシェルではなく、Azure Cloud Shell（Bash）または認証済みのAzure CLIで実行する。

```bash
az vm show \
  --resource-group rg-weekend \
  --name minos \
  --query '{image:storageProfile.imageReference,plan:plan,licenseType:licenseType}' \
  --output json
```

- 今回は元からBYOSイメージを使用するため、イメージ参照とMarketplaceプランを確認する。
- `licenseType` が空でも、元のイメージの課金方式が使われる。空であることだけでPAYGと判断しない。
- PAYGイメージをAzureハイブリッド特典でBYOSに変更した場合は、`licenseType` が `RHEL_BYOS` になる。

BYOSでもAzureのVM、ディスク、パブリックIP等のインフラ料金は発生する。
再作成後は、不要な旧OSディスクやNIC等が残っていないかも確認する。

## 7. 参考資料

- [AzureのRHEL BYOSイメージ](https://learn.microsoft.com/en-us/azure/virtual-machines/workloads/redhat/byos)
- [Linux VMのAzureハイブリッド特典](https://learn.microsoft.com/en-us/azure/virtual-machines/linux/azure-hybrid-benefit-linux)
- [VMと関連リソースの削除](https://learn.microsoft.com/en-us/azure/virtual-machines/delete)
- [VMでのパブリックIPの管理](https://learn.microsoft.com/en-us/azure/virtual-network/ip-services/configure-public-ip-vm)
- [AzureでのSSH鍵の利用](https://learn.microsoft.com/en-us/azure/virtual-machines/linux/ssh-from-windows)
- [OpenSSH ssh-keygenマニュアル](https://man.openbsd.org/ssh-keygen.1)
