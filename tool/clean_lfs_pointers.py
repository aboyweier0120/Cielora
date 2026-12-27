"""把工作区里残留的 Git LFS 指针文件清掉（它们指向已丢失的 LFS 对象）。"""

import os

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
EXTS = (".png", ".ico", ".jar", ".pbxproj", ".metadata")
SKIP_DIRS = {"build", ".dart_tool", ".git", ".idea", "windows\\flutter\\ephemeral"}

removed = []
for dirpath, dirnames, filenames in os.walk(ROOT):
    rel = os.path.relpath(dirpath, ROOT)
    if any(part in rel for part in ("build", ".dart_tool", ".git", "ephemeral")):
        continue
    for name in filenames:
        if not (name.endswith(EXTS) or name == ".metadata"):
            continue
        path = os.path.join(dirpath, name)
        try:
            if os.path.getsize(path) > 200:
                continue
            with open(path, "rb") as f:
                head = f.read(200)
            if b"git-lfs" not in head:
                continue
            os.remove(path)
            removed.append(os.path.relpath(path, ROOT))
        except OSError:
            pass

print(f"删除指针文件 {len(removed)} 个")
for item in removed:
    print("  -", item)
