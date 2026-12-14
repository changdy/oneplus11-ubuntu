set -euo pipefail
here=$(cd -- "$(dirname -- "$0")" && pwd)
repo=${here%/build/hardware-peripherals-20261205/hall-trial}
bundle=$repo/references/oneplus-negroni-arch-linux/patches/linux/local-7.3.bundle
recovered=$(mktemp -d /tmp/salami-mxm1120-source.XXXXXXXX)
commit=b3a55871a46d9148c77a7dbfbefec24138216a5d
object=3e133216241d887bded566e28b07fc4d74c15c04
printf '%s  %s\n' 3f7d4ee6d5546bbe7dbf71e5aff50d66989dd798f74dc84e60286be732f91a5c "$bundle" | sha256sum -c -
git init --bare -q "$recovered"
python3 - "$bundle" <<'PY' | git --git-dir="$recovered" unpack-objects -q -r 2> "$recovered/extract.log" || :
from pathlib import Path
import sys

_, pack = Path(sys.argv[1]).read_bytes().split(b"\n\n", maxsplit=1)
sys.stdout.buffer.write(pack)
PY
printf 'Recovered objects in %s\n' "$recovered"
git --git-dir="$recovered" count-objects
git --git-dir="$recovered" cat-file -e "$commit^{commit}"
# The thin bundle can unpack this new blob without the Negroni parent tree.
printf 'Source blob %s\n' "$object"
git --git-dir="$recovered" cat-file blob "$object" > "$recovered/mxm1120-slider.c"
test "$(git hash-object "$recovered/mxm1120-slider.c")" = "$object"
install -m 644 "$recovered/mxm1120-slider.c" "$here/negroni-mxm1120-slider.c"
