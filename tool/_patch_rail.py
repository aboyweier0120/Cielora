import io, os, re

path = r"C:\Users\d.weier\Doubao\chats\2026-12-25\new-chat-2\tinglan\lib\ui\pages\app_shell.dart"
src = io.open(path, encoding="utf-8").read()

start_marker = "  @override\n  Widget build(BuildContext context) {\n    final colorScheme = Theme.of(context).colorScheme;\n    final isMac = !kIsWeb && defaultTargetPlatform == TargetPlatform.macOS;\n    return Container(\n      width: 88,"
end_marker = "/// 移动端胶囊底栏"

i = src.find(start_marker)
j = src.find(end_marker, i)
assert i > 0, "start not found"
assert j > i, "end not found"
print("replacing", j - i, "chars")

new_block = io.open(os.path.join(os.path.dirname(__file__), "rail_block.dart.txt"), encoding="utf-8").read()
out = src[:i] + new_block + "\n" + src[j:]
io.open(path, "w", encoding="utf-8", newline="\n").write(out)
print("done")
