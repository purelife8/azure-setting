# minosへのIdMサーバー導入

記録日：2026-12-12

RHEL 9.8のminosへ、統合DNS・統合CA付きのRed Hat Identity Management（IdM）サーバーを新規導入する。
VMの作成は[作成・再作成手順](README.md)を参照する。本書は新規構築用であり、構築済みサーバーでインストーラーを再実行するための手順ではない。

導入後は[Azure Filesの構築と自動マウント](azure-files.md)、
[IdMユーザー作成・共有ホーム・SSH公開鍵](idm-users.md)へ進む。

## 1. 構成

| 項目 | 設定 |
|---|---|
| Azure VM名 | `minos` |
| OS | RHEL 9.8（BYOS） |
| サイズ | `Standard_D2as_v6`（2 vCPU、8 GiB） |
| 管理用ローカルユーザー | `azureadmin` |
| ホスト名（FQDN） | `minos.lab.test` |
| IdM DNSドメイン | `lab.test` |
| Kerberosレルム | `LAB.TEST` |
| プライベートIP | `172.16.0.4`（Azure側で静的割り当て） |
| サブネット | `snet-japaneast-1`（`172.16.0.0/24`） |
| 仮想ネットワーク | `vnet-japaneast-1` |
| DNS | IdMに統合 |
| 逆引きゾーン | `0.16.172.in-addr.arpa.` |
| DNS転送先 | Azure DNS `168.63.129.16` |
| 転送ポリシー | `only` |
| CA | IdMに統合した内部CA |
| 時刻同期 | AzureのPHCを使う既存のChrony設定を維持 |
| DNSSEC検証 | 今回の検証環境では無効 |

`lab.test` は今回の検証用ドメインであり、公開DNSへの登録は行わない。
IdMのホスト名・ドメイン・レルムは導入前に確定する。後から名前を変える前提で構築しない。

## 2. 事前確認

minosにSSH接続して実行する。以降、rootシェルに切り替える箇所以外は `azureadmin` からの実行を想定する。

```bash
hostnamectl
ip -4 -brief address
sudo dnf repolist
chronyc tracking
```

| 項目 | 今回確認した状態 |
|---|---|
| OS | Red Hat Enterprise Linux 9.8 |
| ネットワーク | `eth0` に `172.16.0.4/24` |
| 更新元 | RHUIのBaseOS・AppStream等が有効 |
| 時刻同期 | `PHC0` を参照、`Leap status: Normal` |

DNS、Kerberos、Apache、Directory Serverなどを独自構成していない新しい環境で作業する。
IdMにはカーネルでのIPv6有効化が必要だが、AzureのNICにIPv6アドレスを割り当てる必要はない。
必要に応じて `free -h`、`df -h`、`swapon --show` でメモリ・ディスク・スワップも確認する。

### 2.1. プライベートIPを固定する

1. Azure Portalでminosに接続された現在のNICを開く。
2. ［IP構成］→［ipconfig1］を開く。
3. プライベートIPの割り当てを［静的］にし、`172.16.0.4` を指定して保存する。

固定するのはAzure側の割り当てであり、Linuxの `eth0` はDHCPのままにする。
VNetのDNSをminosへ変更する作業は、IdMのインストールと外部名解決の確認が完了してから行う。

## 3. ホスト名とhostsを設定する

```bash
sudo hostnamectl set-hostname minos.lab.test
sudoedit /etc/hosts
```

`/etc/hosts` に次の行を設定する。

```text
172.16.0.4 minos.lab.test minos
```

既存の `minos` または `minos.lab.test` の行があれば、この行に統一する。
IPv4・IPv6の `localhost` 行は残し、IdMのホスト名をループバックアドレスに割り当てない。
FQDNを先、短いホスト名を後に書く。

```bash
hostname -f
getent ahostsv4 minos.lab.test
```

`hostname -f` が `minos.lab.test`、`getent` が `172.16.0.4` を返すことを確認する。
この段階のhostsによる解決確認と、導入後のDNSレコード確認は別に行う。

## 4. パッケージとファイアウォールを設定する

```bash
sudo dnf install -y ipa-server ipa-server-dns bind-utils firewalld
sudo systemctl enable --now firewalld
sudo firewall-cmd --get-active-zones
sudo firewall-cmd --get-default-zone
```

次は既定ゾーンに設定する例。NICに別のゾーンが割り当てられている場合は、各設定コマンドに `--zone=<対象ゾーン>` を付ける。

```bash
sudo firewall-cmd --permanent --add-service=ssh
sudo firewall-cmd --permanent --add-service=freeipa-4
sudo firewall-cmd --permanent --add-service=dns
sudo firewall-cmd --reload
sudo firewall-cmd --list-services
```

AzureのNSGも、クライアントからminosへの次の通信を許可する必要がある。
既存の有効なルールで許可されていれば、重複するルールの追加は不要。

| 用途 | プロトコル | 宛先ポート |
|---|---|---|
| DNS | TCP・UDP | 53 |
| HTTP・HTTPS | TCP | 80、443 |
| Kerberos・パスワード変更 | TCP・UDP | 88、464 |
| LDAP・LDAPS | TCP | 389、636 |

今回のクライアント用の送信元はVNet内の必要な範囲（例：`172.16.0.0/24`）に限定する。
外部からのSSH接続ルールとは分けて扱う。IdM内部で使う8080・8443をNSGに追加する必要はない。
別VMからの到達確認は、クライアントを用意してから行う。

## 5. IdMを初期構成する

rootシェルに切り替え、インストール用のumaskを設定する。

```bash
sudo -i
umask 0022
```

続くインストールと「6. 導入直後の確認」は、このrootシェルで実行する。

```bash
ipa-server-install \
  --hostname=minos.lab.test \
  --domain=lab.test \
  --realm=LAB.TEST \
  --ip-address=172.16.0.4 \
  --setup-dns \
  --forwarder=168.63.129.16 \
  --forward-policy=only \
  --reverse-zone=0.16.172.in-addr.arpa. \
  --no-dnssec-validation \
  --no-ntp
```

パスワードをコマンド引数に含めず、対話形式で入力する。

| 入力項目 | 用途 |
|---|---|
| Directory Manager password | LDAPの特別な管理者 `cn=Directory Manager` |
| IPA admin password | IdMの `admin` ユーザー |

これらはLinuxの `root` や `azureadmin` のパスワードとは別のもの。
実際のパスワードは端末上で入力し、リポジトリには保存しない。

最後の構成確認で、ホスト名・ドメイン・レルム・IP・転送先・逆引きゾーンを確認して `yes` と入力する。
構成処理が完了するまで待つ。

### オプションの意図

| オプション | 今回の意図 |
|---|---|
| `--setup-dns` | 統合DNSを構成する |
| `--forwarder=168.63.129.16` | IdMで管理しない名前をAzureのDNSへ転送する |
| `--forward-policy=only` | 転送対象の問い合わせは設定済み転送先だけを使う |
| `--reverse-zone=0.16.172.in-addr.arpa.` | `172.16.0.0/24` 用の逆引きゾーンを構成する |
| `--no-dnssec-validation` | 今回の検証環境でDNSSEC検証を無効にする |
| `--no-ntp` | 既存のChrony設定をインストーラーで変更しない |

`--no-ntp` は時刻同期を停止する操作ではない。事前に同期が正常であることを確認して使用する。
統合CAは、この新規インストールでは既定で構成される。

## 6. 導入直後の確認

### 6.1. サービスと管理者認証

```bash
ipactl status
kinit admin
ipa user-show admin
```

各サービスが `RUNNING` であること、`kinit` が成功すること、
`ipa user-show admin` で `admin@LAB.TEST` のユーザー情報が取得できることを確認する。

`kinit` にはIPA admin passwordを入力する。Directory Manager passwordは使用しない。

### 6.2. IdMのDNSレコード

```bash
dig @172.16.0.4 +short minos.lab.test A
dig @172.16.0.4 +short -x 172.16.0.4
dig @172.16.0.4 +short _ldap._tcp.lab.test SRV
```

今回確認した結果：

| 問い合わせ | 結果 |
|---|---|
| A | `172.16.0.4` |
| PTR | `minos.lab.test.` |
| LDAP SRV | `0 100 389 minos.lab.test.` |

SRVレコードの優先度・重みの数値は、環境や構成変更によって異なる場合がある。
ここではサービスのポート389と宛先ホストも確認する。

### 6.3. 外部の名前解決

```bash
dig @172.16.0.4 www.redhat.com A +short
```

CNAMEと最終的なIPv4アドレスが返ることを確認する。
今回の実行結果でもCNAMEを経由してIPv4アドレスまで取得できた。返るアドレスは固定値として扱わない。

確認後、rootシェルを終了する。

```bash
exit
```

## 7. Azure VNetのDNSを変更する

導入直後のDNS確認に成功してから、Azure Portalで設定する。

1. ［仮想ネットワーク］→ `vnet-japaneast-1` を開く。
2. ［DNS］または［DNSサーバー］を開く。
3. DNSサーバーを［カスタム］にする。
4. `172.16.0.4` を設定して保存する。

今回のPortal画面で、カスタムDNSが `172.16.0.4` に保存されたことを確認した。
DNSプライベートリゾルバーやAzure Private DNSゾーンは、この構成では追加していない。

VNetに配布するDNSは `172.16.0.4` だけとする。
`168.63.129.16` はIdM側の転送先として使い、`lab.test` を解決できる予備サーバーとしては配布しない。
可用性を高める場合は、別のIdM DNSレプリカを用意する。

### 7.1. 既存VMへの反映とサーバー自身のDNS

VNet設定を継承する既存VMには、再起動等でDHCP設定を更新して反映する。
NIC側に独自のDNSサーバー設定がある場合は、VNet側の設定より優先される。

minos自身は、統合DNSインストーラーによって `/etc/resolv.conf` が `127.0.0.1` を参照する構成になる。
これは自身のDNSを利用するための正常な設定であり、手動で書き換えない。
確認だけ行う場合は次を実行する。

```bash
cat /etc/resolv.conf
```

VNet内のVMがminosをDNSとして使う間はminosを起動しておく。
このDNS設定だけでクライアントがIdMに登録されるわけではなく、クライアント登録は各VMで別途行う。

## 8. 再起動後の確認

以下は最終確認として実施する手順。2026-12-12に、ユーザーが実施した再起動後の実行結果で正常動作を確認した。

minos上で実行する。

```bash
sudo reboot
```

SSH接続が切れるため、起動後に手元のPCから接続し直す。

```powershell
ssh minos-admin
```

再接続したminosで実行する。

```bash
hostname -f
sudo ipactl status
dig +short minos.lab.test A
dig +short -x 172.16.0.4
dig +short _ldap._tcp.lab.test SRV
dig +short www.redhat.com A
chronyc tracking
```

ホスト名、サービス、正引き・逆引き・SRVレコード、外部名解決、時刻同期が維持されることを確認する。
この節の `dig` は `@` を付けず、OSに設定されたDNS経由で問い合わせる。

### 再起動後に確認できた結果

| 項目 | 確認結果 |
|---|---|
| `hostname -f` | `minos.lab.test` |
| `sudo ipactl status` | 表示された全サービスが `RUNNING`、コマンド成功 |
| Aレコード | `172.16.0.4` |
| PTRレコード | `minos.lab.test.` |
| LDAP SRVレコード | `0 100 389 minos.lab.test.` |
| 外部名解決 | `www.redhat.com` のCNAMEとIPv4アドレスを取得 |
| 時刻同期 | `PHC0` を参照、`Leap status: Normal` |

再起動後もFQDN、IdMサービス、OSに設定されたDNS経由の名前解決、時刻同期が維持されている。

## 9. 確認済みの範囲

記録日時点で、ユーザーの実行結果とPortal画面から確認できた範囲を示す。

| 確認項目 | 状態 |
|---|---|
| Azure側のプライベートIP固定 | `172.16.0.4` へ固定済みとの報告あり |
| 導入直後の `ipactl status` | 表示された全サービスが `RUNNING` |
| Kerberos認証・管理者情報の取得（導入直後） | 成功 |
| `@172.16.0.4` に対するA・PTR・LDAP SRV問い合わせ | 成功 |
| `@172.16.0.4` に対する外部名解決 | 成功 |
| VNetのカスタムDNS設定 | `172.16.0.4` の保存をPortalで確認 |
| 再起動後の確認 | FQDN、全サービス、A・PTR・LDAP SRV、外部名解決、時刻同期を確認済み |
| 別VMからのDNS・IdM通信 | 未確認 |
| クライアント登録・Web UIへの接続 | 本手順の確認範囲外 |

## 10. エラー時の確認

インストールに失敗した場合は、まずログを確認する。

```bash
sudo tail -n 100 /var/log/ipaserver-install.log
sudo ipactl status
sudo journalctl -b -p err
```

途中まで構成された状態では、エラー原因とログを確認してから対応を決める。
ログに含まれる情報を確認せずに、構築済みIdMのアンインストールや再構成を行わない。

名前解決の問題では、問い合わせ先を明示して切り分ける。

```bash
dig @172.16.0.4 minos.lab.test A
dig @172.16.0.4 www.redhat.com A
dig @168.63.129.16 www.redhat.com A
```

ローカルで成功して別VMから失敗する場合は、クライアントのDNS設定、NSG、firewalldの対象ゾーンを確認する。
外部名解決だけ失敗する場合は、転送先への問い合わせ結果とIdMのDNS設定を確認する。

## 11. 参考資料

- [RHEL 9: IdMサーバー導入の前提条件](https://docs.redhat.com/en/documentation/red_hat_enterprise_linux/9/html/installing_identity_management/preparing-the-system-for-ipa-server-installation_installing-identity-management)
- [RHEL 9: 統合DNS・統合CA付きIdMサーバーの導入](https://docs.redhat.com/en/documentation/red_hat_enterprise_linux/9/html/installing_identity_management/installing-an-ipa-server-with-integrated-dns_installing-identity-management)
- [RHEL 9: IdMでのDNS管理](https://docs.redhat.com/en/documentation/red_hat_enterprise_linux/9/html-single/working_with_dns_in_identity_management/index)
- [Azure: VNetのDNSサーバー変更](https://learn.microsoft.com/en-us/azure/virtual-network/manage-virtual-network#change-dns-servers)
- [Azure: 名前解決の構成](https://learn.microsoft.com/en-us/azure/virtual-network/virtual-networks-name-resolution-for-vms-and-role-instances)
- [Azure: 168.63.129.16の役割](https://learn.microsoft.com/en-us/azure/virtual-network/what-is-ip-address-168-63-129-16)
