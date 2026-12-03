# 原厂备份

`stock-20261203/` 包含三组 PHB110 原厂备份的加密分卷。归档包括硬件资料、A/B 槽的启动镜像、六个 UFS 逻辑盘的主备 GPT，以及基带、NV 和校准分区。Android 用户数据分区的内容需要另行备份。

原始资料可能带有设备标识、无线地址和校准数据。Git 中保存的是 [age](https://github.com/FiloSottile/age) 加密后的分卷及密文校验清单。建档时先核对三组原始 SHA-256 清单，再将分卷按序拼接、解密，并逐文件和原始备份比对。

## 解包与校验

初次归档的解密密钥保存在建档电脑 Windows 用户目录的 `%LOCALAPPDATA%\OnePlus11Ubuntu\backup-keys\stock-backup-20261203.agekey`。密钥文件仅授予该 Windows 用户和 SYSTEM 访问权限。请单独保管密钥，恢复时在 Linux 或 WSL 中指定该文件的实际路径。

在仓库根目录执行。需要 `age`、`zstd`、GNU tar 和 GNU coreutils。

```bash
key=/path/to/stock-backup-20261203.agekey
archive="$(pwd)/backups/stock-20261203"
(cd "$archive" && sha256sum -c SHA256SUMS)
umask 077
restored="$(mktemp -d)"
set -o pipefail
cat "$archive"/stock.tar.zst.age.[0-9][0-9][0-9] |
    age -d -i "$key" |
    zstd -d |
    tar -xf - -C "$restored"
for backup in "$restored"/PHB110-*; do
    (cd "$backup" && sha256sum -c SHA256SUMS) || exit
done
printf 'Restored backup directory: %s\n' "$restored"
```

使用 `scripts/archive-device-backups.sh` 生成新归档。该脚本以包含各次备份目录的父目录、仓库外的 age 密钥和新归档路径为参数。
