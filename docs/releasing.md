# pile 发布流程

**打包 → 提交代码 → GitHub 上传安装包 → 同步更新源 → 推送部署。**

以下以 `1.5.0` 为例，所有命令在仓库根目录执行。发布其他版本时替换版本号。

## 1. 准备版本和更新说明

- `Resources/Info.plist`：版本号 `CFBundleShortVersionString` 为 `1.5.0`，build number `CFBundleVersion` 为 `10`。
- `docs/releases/1.5.0.md`：写这次更新内容。

本次已经准备好。以后每次发布都要增加版本号和 build number。

## 2. 打包并提交代码

```bash
./Scripts/build-dmg.sh release
codesign --verify --deep --strict build/pile.app
hdiutil verify build/pile-1.5.0.dmg
```

全部成功后，提交本次代码、版本号和更新说明，推送到 `main`。

要上传的文件是 **`build/pile-1.5.0.dmg`**。暂存更新源在 `build/updates/appcast.xml`，此时不用手动复制。

## 3. 发布 Release 并同步更新源

```bash
./Scripts/release.sh
```

脚本会用 `gh` 创建 GitHub Release、上传 `build/pile-$VERSION.dmg`、等待附件可下载后运行 `publish-updates.sh`，最后提交并推送 `site/appcast.xml`。需要先安装 `gh` 并执行 `gh auth login`。

如果不想用脚本，也可以按原来的方式手动操作：

- 在 GitHub 上传安装包：[创建 Release](https://github.com/akira1ce/pile/releases/new)，Tag 为版本号（不加 `v`），标题为 `pile v版本号`，说明粘贴 `docs/releases/版本号.md`，附件上传 `build/pile-版本号.dmg`，然后 **Publish release**。
- 发布后运行 `./Scripts/publish-updates.sh` 同步 `site/appcast.xml`。

遇到 **404**：检查 Release 是否已发布、Tag 是否为版本号、附件是否为 `pile-版本号.dmg`。如果重新打包，必须重新上传新的 DMG；安装包和更新源要来自同一次打包，不要手动修改已签名的 XML。

## 4. 检查更新源

使用 `release.sh` 时，更新源已自动提交并推送，只需等待 [GitHub Actions](https://github.com/akira1ce/pile/actions) 的 **Deploy site** 成功。
如果手动执行，则运行：

```bash
git add site/appcast.xml
git commit -m "feat(appcast): publish signed 版本号 release feed"
git push origin main
```

部署完成后用旧版 pile 点击「检查更新」，确认能下载安装，并检查设置和辅助功能权限。

网站下载按钮、页脚如显示旧版本，同步修改 `site/index.html` 后一起提交。

## 换构建机器时

迁移原应用签名证书及其私钥、原 Sparkle 更新密钥。`setup-updates.sh` 是首次配置用的，不需要每次发布都运行；不要生成替代旧密钥的新密钥。
