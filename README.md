# poteto-like

最小可運作的 Linux 核心模組範例：載入時印出訊息，卸載時再印出另一則訊息。並附上本機建置、QEMU 測試，以及 GitHub Actions CI/CD。

**注意：`.ko` 只能載入「建置當下那一個確切核心版本」。** 核心版本、組態或 ABI 只要不同，`insmod` 就會因 vermagic 不符而失敗。請針對目標機器的 `uname -r` 重新建置。

## 本機建置

需要與目前執行核心相符的 headers，以及基本編譯工具：

```bash
sudo apt-get update
sudo apt-get install -y build-essential linux-headers-$(uname -r) libelf-dev
make
```

產物是目前目錄的 `hello.ko`。

## 載入與卸載

```bash
sudo insmod hello.ko
sudo dmesg | tail
# 應看到：hello: module loaded

sudo rmmod hello
sudo dmesg | tail
# 應看到：hello: module unloaded
```

若出現 `Invalid module format`，代表這個 `hello.ko` 不是為目前核心建置的。

## 在本機跑 QEMU 測試

測試腳本會：

1. 從 [Ubuntu mainline](https://kernel.ubuntu.com/mainline/) 下載指定版本的 headers 與 kernel image
2. 用倉庫內固定的 Kernel PPA 金鑰驗證 `CHECKSUMS.gpg`，再核對 SHA-256
3. 針對該核心建置模組
4. 用小型 initramfs 啟動 QEMU，實際 `insmod` / `rmmod`
5. 確認核心日誌同時出現載入與卸載訊息；失敗則以非零狀態結束

```bash
sudo apt-get update
sudo apt-get install -y \
  build-essential libelf-dev libssl-dev flex bison \
  qemu-system-x86 busybox-static cpio \
  gnupg ca-certificates curl
# Ubuntu 24.04 預設 GCC 13 無法編譯目前的 mainline headers，請再安裝：
# sudo apt-get install -y gcc-14

# CI 目前測試的其中一個版本
./scripts/qemu-test.sh 6.12.124
```

有 `/dev/kvm` 時會使用硬體加速，否則退回 TCG 軟體模擬。成功時會看到 `QEMU test passed`，並在 `out/hello-<version>.ko` 留下該核心的模組。

目前 Ubuntu mainline 建置使用 GCC 15。測試腳本會優先選 `gcc-15`，其次 `gcc-14`。Ubuntu 24.04 預設的 GCC 13 不夠新。

目前腳本固定測試這些長期支援版本：

- 6.6.167
- 6.12.124
- 6.18.71

## CI/CD

工作流程定義在 [`.github/workflows/ci.yml`](.github/workflows/ci.yml)。

**CI（Pull Request 與推送到 `main`）**

- 權限預設為 `contents: read`
- 第三方 Action 固定在完整 commit SHA
- 對上述三個核心版本各跑一個 job：建置模組、在 QEMU 裡載入與卸載、檢查核心日誌
- 任一版本失敗，該次 CI 即失敗

**CD（推送 `v*` 標籤）**

- 先跑與 CI 相同的建置與 QEMU 測試
- 測試全部通過後，以 `contents: write` 建立 GitHub Release
- 上傳三個核心各自的 `hello-<version>.ko` 以及 `SHA256SUMS`

請只把對應核心版本的 `.ko` 拿到相同版本的機器上載入。
