# IdMユーザー作成・共有ホーム・SSH公開鍵

記録日：2026-12-12

minosのIdMに `asano` を追加し、共有ホームとSSH鍵認証を利用する手順。
[IdMサーバー導入](idm-server.md)と[Azure Filesの構築・自動マウント](azure-files.md)が完了していることを前提とする。

## 1. アカウントの構成

| 項目 | 設定 |
|---|---|
| ユーザー名 | `asano` |
| 名・姓 | Hiroyoshi / Asano |
| Kerberosプリンシパル | `asano@LAB.TEST` |
| ホーム | `/home/asano`（Azure Files上） |
| シェル | `/bin/bash` |
| UID・GID | IdMが自動割り当て。今回の値は双方 `980200003` |
| グループ | 作成時の個人用グループと `ipausers` |
| SSH公開鍵 | IdMに登録し、SSSD経由で参照 |
| PC側の接続用別名 | `minos` |

`azureadmin` は管理用ローカルユーザーで、ホームは `/localhome/azureadmin`、PCの接続用別名は `minos-admin`。
IdMの `admin` はIdM管理用のアカウントであり、この2つのLinuxユーザーとは別のもの。

本手順では一般ユーザーを作成する。sudo権限やIdM管理者権限を付与する操作は含めない。
`useradd` で同名のローカルユーザーを別に作成する必要はない。

## 2. ユーザーを登録する

`azureadmin` でminosへSSH接続し、rootで実行する。

```bash
sudo -i
kinit admin

ipa user-add asano \
  --first=Hiroyoshi \
  --last=Asano \
  --homedir=/home/asano \
  --shell=/bin/bash \
  --password
```

初期パスワードは対話形式で入力する。コマンドの引数やリポジトリに実際のパスワードを残さない。
別のユーザーを追加するときはログイン名、名・姓、ホームのパスをそのユーザーに合わせる。
UID/GIDは手動指定せず、IdMに割り当てさせる。

```bash
ipa user-show asano
id asano
getent passwd asano
```

IdMの登録とOS側の名前解決の両方を確認する。
同名ユーザーが既に存在する場合は `ipa user-show` で確認し、新規作成やパスワード設定を繰り返さない。
作成直後にOS側で見つからない場合は、SSSDやIdMへの通信を確認する。

## 3. 共有ホームを作成する

ユーザーの登録と、ホームのディレクトリ作成は別の操作。
この構成では管理者が共有上に一度作成し、各クライアントから同じディレクトリを利用する。

まず `/home` を実際にマウントさせ、NFSであることを確認する。

```bash
ls -la /home/
findmnt -M /home -t nfs4
```

`nfs4` の共有が表示されたことを確認してから、rootで実行する。

```bash
mkhomedir_helper asano 0077
ls -ld /home/asano
```

`mkhomedir_helper` はユーザー情報のホームパスを使い、`/etc/skel` の内容をコピーしてUID/GIDを設定する。
`0077` はディレクトリのモードではなくumaskで、作成されるホームの権限は `0700`（`drwx------`）になる。
Azure Filesの現在のNoRootSquash設定と、rootからの書き込みができるマウントを前提とする。

**既にディレクトリが存在する場合、内容や権限は変更しない。**
作成済みのホームを削除して作り直す必要はない。既存の権限を直す場合は、別途所有者とモードを確認して変更する。
このコマンドを一度実行することと、PAMで初回ログイン時のホーム作成を全体に有効化することは別の設定。

手動で初期化する場合は、前のコマンドの代わりに次を使える。新規の空のホームに対する例であり、既存ホームへの上書きに使わない。

```bash
install -d -m 0700 -o asano -g "$(id -gn asano)" /home/asano
cp -r /etc/skel/. /home/asano/
chown -R asano:"$(id -gn asano)" /home/asano
chmod 0700 /home/asano
```

SELinuxの `use_nfs_home_dirs` は[Azure Filesの手順](azure-files.md)で有効にしている。
この共有上へローカルXFSと同じラベルを `restorecon` で付ける手順は含めない。

## 4. 初期パスワードを変更して認証を確認する

rootのまま次を実行できる。

```bash
kinit asano
```

初期パスワードを入力し、次の表示に従って利用者用の新しいパスワードに変更する。

```text
Password expired. You must change it now.
Enter new password:
Enter it again:
```

`Password incorrect` が出た場合は認証失敗であり、変更完了ではない。
今回も最初に入力誤りがあり、その後正しい初期パスワードで変更に成功した。
変更後にIdMユーザー情報を確認した時点で `Password: True` と `Kerberos keys available: True` を確認している。

確認用のチケットを破棄する場合：

```bash
kdestroy
```

`kinit asano` はKerberosチケットを取得する操作であり、Linuxシェルの実行ユーザーを変更しない。
引き続きIdMの管理操作をする場合は `kinit admin` で管理者として認証し直す。

## 5. ユーザーとして共有ホームを確認する

rootから切り替える。

```bash
su - asano

id
echo "$HOME"
pwd

touch ~/home-test
ls -l ~/home-test
rm ~/home-test

exit
```

`id` でIdMのUID/GID、`HOME` と `pwd` で `/home/asano` を確認する。
ファイルの所有者が `asano` で、作成・削除できれば共有ホームの利用を確認できる。
`su` の確認は、PCからのSSH鍵認証の確認とは分けて行う。

## 6. SSH公開鍵をIdMに登録する

### 6.1. PCで公開鍵を用意する

既存のユーザー用鍵があれば、その公開鍵を使用する。
新しく作成する場合のLinux・WSL等の例：

```bash
ssh-keygen -t ed25519 -f "$HOME/.ssh/id_ed25519_asano" -C "asano"
cat "$HOME/.ssh/id_ed25519_asano.pub"
```

WindowsのPowerShellを使う場合：

```powershell
ssh-keygen -t ed25519 -f "$HOME/.ssh/id_ed25519_asano" -C "asano"
Get-Content "$HOME/.ssh/id_ed25519_asano.pub"
```

既存ファイルの上書き確認が出た場合は、既に利用中の鍵か確認する。
表示した `ssh-ed25519 ... コメント` の1行全体を使う。
秘密鍵（拡張子 `.pub` のない側）はPCに保管し、IdMやこのリポジトリへ登録しない。

### 6.2. minosから登録する

rootまたはIdMのユーザー管理権限があるアカウントで実行する。
以下はrootから `admin` で認証する例。

```bash
kinit admin
read -r -p '公開鍵を1行で貼り付けてください: ' asano_pubkey
ipa user-mod asano --sshpubkey="$asano_pubkey"
unset asano_pubkey

ipa user-show asano
```

`SSH public key fingerprint` が表示されることを確認する。
実際の公開鍵の本文や指紋は、このリポジトリには保存しない。

`--sshpubkey` は登録済みの鍵一覧を置き換える。
既存の鍵を残して複数登録する場合は、残す鍵も含めて `--sshpubkey` を複数指定する。

```bash
ipa user-mod asano \
  --sshpubkey="$(cat /path/to/key1.pub)" \
  --sshpubkey="$(cat /path/to/key2.pub)"
```

`/path/to/...` はminos側にある公開鍵ファイルのパスへ置き換える。
既存鍵の一覧が分からないまま実行しない。
Web UIを使う場合は［Identity］→［Users］→［asano］→［SSH public keys］から追加して保存できる。

### 6.3. SSSD・SSHからの参照を確認する

minosのrootで実行する。

```bash
sss_ssh_authorizedkeys asano
sshd -T | grep '^authorizedkeyscommand'
```

登録した公開鍵が取得できること、SSHの参照コマンドが `/usr/bin/sss_ssh_authorizedkeys` であることを確認する。
IdMサーバー・クライアントの構築時にSSH連携を構成していることが前提。
参照コマンドが `none` の場合や鍵が表示されない場合は、SSH連携とSSSDの状態を調べる。
今回の標準手順ではIdMの鍵をSSSD経由で取得するため、ホームの `authorized_keys` へ手動配布する作業は含めない。

登録直後の古いキャッシュが疑われる場合は、対象ユーザーのみ無効化して再取得する。

```bash
sss_cache -u asano
sss_ssh_authorizedkeys asano
```

## 7. PCからSSH接続する

PCの `~/.ssh/config` に、`asano` 用の接続設定を追加する。
`<PUBLIC_IP>` はAzure Portalの `minos-ip` の現在のアドレスへ、秘密鍵のパスは実際のものへ置き換える。

```sshconfig
Host minos
    HostName <PUBLIC_IP>
    User asano
    IdentityFile ~/.ssh/id_ed25519_asano
    IdentitiesOnly yes
```

既存の `minos-admin` は、`User azureadmin` と管理者用の秘密鍵で接続する設定として維持する。
PC側の別名 `minos` と、AzureのVM名、IdMのホストFQDNは役割が異なる。

```bash
ssh minos
```

接続したminosで確認する。

```bash
whoami
pwd
```

`asano` と `/home/asano` が表示されれば成功。
確認中は別の端末で管理用接続も維持する。
既存の `minos-admin` の接続先を利用して試す場合は、ユーザー名を指定して接続できる。

```bash
ssh -l asano -i "$HOME/.ssh/id_ed25519_asano" -o IdentitiesOnly=yes minos-admin
```

鍵で接続できない場合は、接続元PCで `ssh -v minos`、サーバーの管理者接続で次を確認する。

```bash
sudo journalctl -b -u sshd --no-pager -n 60
sudo sss_ssh_authorizedkeys asano
```

公開鍵登録とSSHの認証方式、IdMのアカウント状態・HBACによるログイン許可は別に確認する。
鍵が取得できるだけで、あらゆるホストへのログインやsudoが許可されるわけではない。

## 8. 再起動後と確認済みの範囲

再起動は `azureadmin` から行い、`asano` で再接続してホームを確認する。
起動直後にホームへ移動できなかった場合の原因と対策は、[Azure Filesの起動時DNS対策](azure-files.md)を参照する。
準備確認サービスの待機中はSSHサーバー全体がまだ起動しておらず、どちらのユーザーでも接続が拒否される場合がある。

| 項目 | 確認結果 |
|---|---|
| IdMユーザー `asano` | 作成済み、`/home/asano`・`/bin/bash` を確認 |
| UID・GID | 双方 `980200003` |
| 初期パスワード変更 | `kinit asano` で成功 |
| 共有ホームへのアクセス | `su - asano`、本人によるファイル作成・削除を確認 |
| IdMへの公開鍵登録 | Ed25519鍵の指紋表示を確認 |
| PCからのSSH | `ssh minos` で `whoami=asano`、`pwd=/home/asano` を確認 |
| 起動時対策後のSSH | 待機後に接続成功、ホーム警告なしを確認 |
| 他のIdMクライアントからのログイン | 未確認 |
| sudo権限の付与 | 本手順では未実施 |

これらはユーザーが提示した実行結果で確認したもの。文書作成時にVM上で再実行した結果ではない。

## 9. 参考資料

- [RHEL 9: CLIによるIdMユーザー管理](https://docs.redhat.com/en/documentation/red_hat_enterprise_linux/9/html/managing_idm_users_groups_hosts_and_access_control_rules/managing-user-accounts-using-the-command-line_managing-users-groups-hosts)
- [RHEL 9: ユーザー・ホストのSSH公開鍵管理](https://docs.redhat.com/en/documentation/red_hat_enterprise_linux/9/html/managing_idm_users_groups_hosts_and_access_control_rules/managing-public-ssh-keys_managing-users-groups-hosts)
- [Linux-PAM: mkhomedir_helperマニュアル](https://man.archlinux.org/man/core/pam/mkhomedir_helper.8.en)
- [OpenSSH: ssh-keygen](https://man.openbsd.org/ssh-keygen.1)
- [OpenSSH: SSHクライアント設定](https://man.openbsd.org/ssh_config.5)
