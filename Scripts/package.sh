#!/bin/bash
# Build the committed sources without local signing or automatic installation.
set -euo pipefail
cd "$(dirname "$0")/.."
commit=$(git rev-parse --verify HEAD)
mkdir -p .build dist
work=$(mktemp -d "$PWD/.build/distribution.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
git archive "$commit" | tar -xf - -C "$work"
"$work/build.sh" --no-install

app="$work/dist/Winify.app"
plist="$app/Contents/Info.plist"
version=$(plutil -extract CFBundleShortVersionString raw "$plist")
build=$(plutil -extract CFBundleVersion raw "$plist")
arch=$(uname -m)
name="Winify-$version-$build-$arch"
metadata=$(/usr/bin/codesign -dvvv "$app" 2>&1)
hash=$(awk -F= '/^CDHash=/{print $2}' <<< "$metadata")
if [[ ! "$hash" =~ ^[a-f0-9]{40}$ ]] || ! grep -qx 'Signature=adhoc' <<< "$metadata"; then
    echo "Expected an ad-hoc signature for the distribution build" >&2
    exit 1
fi

# Check the copy users will extract, including the sealed Finder extension.
/usr/bin/ditto -c -k --keepParent --norsrc --noextattr "$app" "$work/$name.zip"
/usr/bin/ditto -x -k "$work/$name.zip" "$work/verify"
copy="$work/verify/Winify.app"
/usr/bin/codesign --verify --deep --strict -R="cdhash H\"$hash\"" "$copy"
test -x "$copy/Contents/PlugIns/WinifyFinder.appex/Contents/MacOS/WinifyFinder"
digest=$(shasum -a 256 "$work/$name.zip" | awk '{print $1}')
cat > "$work/$name.md" <<EOF
# Winify $version · 构建 $build · $arch

解压 \`$name.zip\`，把 Winify.app 拖到「应用程序」，再双击打开。此版本使用临时签名，未经 Apple 公证。更新后可能需要重新授权。

如果系统只提示无法验证开发者或无法检查软件，确认来源可信后，可在「系统设置 → 隐私与安全性」中选择「仍要打开」。如果系统提示恶意软件、文件损坏或校验失败，请停止操作。

也可以从可信的发布页面复制下面这条命令。它会校验此版本的应用和内嵌扩展，成功后仅移除该应用的下载隔离标记并尝试打开。请核对路径，勿使用其他版本的命令。

\`\`\`sh
/usr/bin/codesign --verify --deep --strict -R='cdhash H"$hash"' /Applications/Winify.app && /usr/bin/xattr -d com.apple.quarantine /Applications/Winify.app && /usr/bin/open /Applications/Winify.app
\`\`\`

- 源码提交 \`$commit\`
- ZIP 文件 SHA-256 \`$digest\`
EOF
mv "$work/$name.zip" "$work/$name.md" dist/
echo "Created dist/$name.zip and dist/$name.md"
