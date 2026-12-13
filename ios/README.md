# ios/ — 原生版构建入口

这里只有一个 `project.yml`：GitHub Actions 的 **Build IPA** 工作流
（`.github/workflows/build-ipa.yml`，推送 `ios/**` 触发）在此目录执行
XcodeGen，跨目录引用 `../ios-native/` 的全原生源码打包未签名 IPA
（工件名 `YiQiLaiGuanDan-ipa`）。

旧壳版（WKWebView）源码不在这里，完整备份在仓库根目录
`ios-shell-backup/`，需要回退时把那里的文件拷回本目录即可。

<!-- rebuild trigger: trustee dim per-card + instant peek -->

<!-- rebuild trigger 2 -->

<!-- rebuild trigger 3 -->

<!-- rebuild trigger 4: right-side peek instant + lighter trustee dim -->
