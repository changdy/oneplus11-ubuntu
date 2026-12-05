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

## 2026-12-05 实机复核与增量

重新核对初始归档的三个密文分卷后，流式解密并与本机受控副本比对，338 个普通文件全部相同。三组内层清单的 280、22、9 项均通过。273 份原厂配置的传输记录匹配，另核对了本台 Android 安全设置保存的蓝牙地址。Wi-Fi 出厂 MAC 尚缺独立的原厂读数。

| 备份 | 在当前 COS15 手机上复查的结果 |
| --- | --- |
| 两槽的 `boot`、`init_boot`、`vendor_boot`、`dtbo`、`vbmeta` | 10/10 与原档 SHA-256 相同。 |
| 六个 UFS LUN 的主备 GPT | 12/12 与现机相同。另将原档 GPT 放回对应容量、4096 字节逻辑扇区的六块内存模拟盘，核对保护 MBR、主备表头的相互指向、表头与分区项 CRC32、主备分区项一致性。19 个原始分区镜像大小与恢复出的 GPT 边界相符。 |
| `fsg`、`fsc`、`oplusstanvbk_a`、`oplusstanvbk_b`、`oplusdycnvbk`、`ocdt` | 6/6 与原档 SHA-256 相同。 |
| `persist`、`modemst1`、`modemst2` | 三项现值与初始快照不同，原因未判定。已从只读 UFS 两次读取，以同一收件公钥加密另存到 [当日增量](stock-delta-20261205/SHA256SUMS)。增量解密后的长度和 SHA-256 全部匹配手机端独立读取的值。 |

初始归档和增量共同保存两个时间点。涉及校准或基带恢复时，按同一台设备、所需时间点和故障范围选择，日常恢复 Ubuntu 启动用不上这些分区。Android 个人数据、完整 `super` 内容和整机救砖包不在这两份归档中。

同日也复查了建档电脑用户目录下的 `OnePlus11-Backups/PHB110-20261203`。里面是硬件配置、启动/GPT 和原始校准分区三组资料。机主随后确认这是一台空白测试机，本轮跳过个人文件和应用数据备份。

复查原 A 槽时，Android 的 `cmd wifi help` 未列出读取出厂地址的命令，`dumpsys wifi` 中带 factory MAC 标签的行也未给出地址。Wi-Fi 出厂 MAC 的单独核对仍待现场取得可信原厂读数。此项不影响已完成的原始校准分区字节校验。

用当前手机信任的 OTA 证书独立验签 831 版更新元数据，再将归档的启动分区与签名清单对照。原 A 槽的 `boot`、`init_boot`、`vendor_boot`、`dtbo` 和 `vbmeta` 在官方镜像覆盖范围内全部相符，其中 `vbmeta` 覆盖前 12,288 字节。B 槽的五项摘要均与该版本不同，B 槽的实际开机能力尚待验证。当前用于回退的实测基线是原 A 槽。

增量解包示例沿用上文的 `key`。在受控的 Linux 或 WSL 目录中执行，输出目录只用于这份增量。

```bash
(
    set -euo pipefail
    umask 077
    cd backups/stock-delta-20261205
    sha256sum -c SHA256SUMS
    delta=$(mktemp -d)
    age -d -i "$key" stock.tar.zst.age.000 | zstd -qd | tar -xf - -C "$delta"
    (cd "$delta" && sha256sum -c SHA256SUMS)
    printf 'Verified increment: %s\n' "$delta"
)
```
