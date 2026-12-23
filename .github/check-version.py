# Prints the embedded engine's $global:Version; release tags must match it.
import re

src = open('host.ps1', encoding='utf-8-sig').read()
block = re.search(r"(?ms)^\$__CoreText = @'\r?\n(.*?)\r?\n^'@", src).group(1)
core = "\n".join(line[1:] for line in re.split(r"\r?\n", block))
print(re.search(r"\$global:Version\s*=\s*'([^']+)'", core).group(1))
