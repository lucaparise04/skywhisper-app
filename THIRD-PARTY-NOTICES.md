# Third-party notices

SkyWhisper is built on the open-source software, models and typeface listed below. Each one keeps its own license; the name,
version, license and a link to the license text (or the text itself, where noted) are given for every item. This file is generated
by `scripts/compartir/avisos.sh` from `Engine/requirements.lock` and `scripts/compartir/licencias.tsv`: do not edit it by hand.

SkyWhisper itself has no third-party Swift dependencies: it uses only the frameworks that ship with macOS and the Swift toolchain.

## Python runtime

| Name | Version | License | Text |
|---|---|---|---|
| CPython | 3.12.16 | PSF-2.0 | <https://docs.python.org/3/license.html> |

## Models (downloaded when the app is installed, not stored in this repository)

| Name | Revision | License | Text |
|---|---|---|---|
| Qwen3-4B-Instruct-2507 (MLX 4-bit conversion) | mlx-community/Qwen3-4B-Instruct-2507-4bit, main@50d4277 | Apache-2.0 | <https://huggingface.co/mlx-community/Qwen3-4B-Instruct-2507-4bit> |
| whisper-large-v3-turbo (MLX conversion) | mlx-community/whisper-large-v3-turbo, main@a4aaeec | MIT | <https://huggingface.co/openai/whisper-large-v3-turbo> |

- **Qwen3-4B-Instruct-2507 (MLX 4-bit conversion)**: The cards of the conversion and of the original model (Qwen/Qwen3-4B-Instruct-2507) declare Apache-2.0.
- **whisper-large-v3-turbo (MLX conversion)**: The card of the MLX conversion declares no license; it is a conversion of the OpenAI model, whose card and repository (https://github.com/openai/whisper) declare MIT.

## Typeface (included in this repository)

| Name | Version | License | Text |
|---|---|---|---|
| Righteous Regular | 1.000 | OFL-1.1 | [assets/fonts/OFL-Righteous.txt](assets/fonts/OFL-Righteous.txt) |

## Libraries inside the embedded Python (compiled into `libpython3.12.dylib`)

The Python runtime above is a self-contained build that carries these C libraries inside its own binary; each one keeps its license.
The text of each license is included with the app (see the links). The standard libraries of macOS that Python also uses (zlib, libedit, ncurses)
are not shipped: they belong to the system.

| Name | Version | License | Text |
|---|---|---|---|
| bzip2 / libbzip2 | 1.0.8 | bzip2-1.0.6 | [scripts/instalable/licencias/bzip2.txt](scripts/instalable/licencias/bzip2.txt) |
| Expat | 2.11.0 | MIT | [scripts/instalable/licencias/expat-MIT.txt](scripts/instalable/licencias/expat-MIT.txt) |
| HACL* (verified hash functions) | built into CPython 3.12.16 | MIT OR Apache-2.0 | [scripts/instalable/licencias/apache-2.0.txt](scripts/instalable/licencias/apache-2.0.txt) |
| libffi | built into CPython 3.12.16 | MIT | [scripts/instalable/licencias/libffi-MIT.txt](scripts/instalable/licencias/libffi-MIT.txt) |
| liblzma (XZ Utils) | built into CPython 3.12.16 | 0BSD | [scripts/instalable/licencias/xz-liblzma-0BSD.txt](scripts/instalable/licencias/xz-liblzma-0BSD.txt) |
| libmpdec (mpdecimal) | built into CPython 3.12.16 | BSD-2-Clause | [scripts/instalable/licencias/libmpdec-BSD-2-Clause.txt](scripts/instalable/licencias/libmpdec-BSD-2-Clause.txt) |
| OpenSSL | 3.5.9 | Apache-2.0 | [scripts/instalable/licencias/apache-2.0.txt](scripts/instalable/licencias/apache-2.0.txt) |
| SQLite | built into CPython 3.12.16 | blessing (public domain) | [scripts/instalable/licencias/sqlite-public-domain.txt](scripts/instalable/licencias/sqlite-public-domain.txt) |

- **bzip2 / libbzip2**: Version read from the strings of libpython3.12.dylib; used by the bz2 module.
- **Expat**: Version read from the strings of libpython3.12.dylib; used by pyexpat (XML).
- **HACL* (verified hash functions)**: Used by hashlib (SHA-3). Dual-licensed; SkyWhisper redistributes it under the Apache-2.0 terms, whose text is linked.
- **libffi**: Used by the ctypes module.
- **liblzma (XZ Utils)**: Used by the lzma module. Text read from the XZ Utils 5.8.4 release (the version string 5.8.4 is also in the binary).
- **libmpdec (mpdecimal)**: Used by the decimal module. Text read from the 4.0.1 release; the license is the same for every release.
- **OpenSSL**: Version read from the strings of libpython3.12.dylib; used by the ssl and hashlib modules. Copyright line of the OpenSSL Project: see https://github.com/openssl/openssl
- **SQLite**: Used by the sqlite3 module; the exact SQLite version was not read.

## Python packages (43, pinned with hashes in `Engine/requirements.lock`)

| Package | Version | License | Page |
|---|---|---|---|
| annotated-doc | 0.0.7 | MIT | <https://pypi.org/project/annotated-doc/0.0.7/> |
| annotated-types | 0.8.0 | MIT | <https://pypi.org/project/annotated-types/0.8.0/> |
| anyio | 4.16.0 | MIT | <https://pypi.org/project/anyio/4.16.0/> |
| click | 8.5.1 | BSD-3-Clause | <https://pypi.org/project/click/8.5.1/> |
| filelock | 4.6.0 | MIT | <https://pypi.org/project/filelock/4.6.0/> |
| fsspec | 2026.9.0 | BSD-3-Clause | <https://pypi.org/project/fsspec/2026.9.0/> |
| h11 | 0.16.0 | MIT | <https://pypi.org/project/h11/0.16.0/> |
| hf-xet | 1.8.2 | Apache-2.0 | <https://pypi.org/project/hf-xet/1.8.2/> |
| httpcore2 | 2.18.1 | BSD-3-Clause | <https://pypi.org/project/httpcore2/2.18.1/> |
| httpx2 | 2.18.1 | BSD-3-Clause | <https://pypi.org/project/httpx2/2.18.1/> |
| huggingface-hub | 2.7.0 | Apache-2.0 | <https://pypi.org/project/huggingface-hub/2.7.0/> |
| idna | 3.22 | BSD-3-Clause | <https://pypi.org/project/idna/3.22/> |
| jinja2 | 3.1.6 | BSD-3-Clause | <https://pypi.org/project/jinja2/3.1.6/> |
| kernels | 0.19.1 | Apache-2.0 | <https://pypi.org/project/kernels/0.19.1/> |
| markdown-it-py | 4.3.0 | MIT | <https://pypi.org/project/markdown-it-py/4.3.0/> |
| markupsafe | 3.0.4 | BSD-3-Clause | <https://pypi.org/project/markupsafe/3.0.4/> |
| mdurl | 0.1.2 | MIT | <https://pypi.org/project/mdurl/0.1.2/> |
| mlx | 0.32.5 | MIT | <https://pypi.org/project/mlx/0.32.5/> |
| mlx-lm | 0.32.2 | MIT | <https://pypi.org/project/mlx-lm/0.32.2/> |
| mlx-metal | 0.32.5 | MIT | <https://pypi.org/project/mlx-metal/0.32.5/> |
| mlx-whisper | 0.4.3 | MIT | <https://pypi.org/project/mlx-whisper/0.4.3/> |
| more-itertools | 11.2.1 | MIT | <https://pypi.org/project/more-itertools/11.2.1/> |
| numpy | 2.5.5 | BSD-3-Clause AND 0BSD AND MIT AND Zlib AND CC0-1.0 | <https://pypi.org/project/numpy/2.5.5/> |
| packaging | 26.4 | Apache-2.0 OR BSD-2-Clause | <https://pypi.org/project/packaging/26.4/> |
| protobuf | 7.37.0 | BSD-3-Clause | <https://pypi.org/project/protobuf/7.37.0/> |
| pydantic | 2.14.4 | MIT | <https://pypi.org/project/pydantic/2.14.4/> |
| pydantic-core | 2.50.5 | MIT | <https://pypi.org/project/pydantic-core/2.50.5/> |
| pygments | 2.21.0 | BSD-2-Clause | <https://pypi.org/project/pygments/2.21.0/> |
| pyyaml | 6.0.4 | MIT | <https://pypi.org/project/pyyaml/6.0.4/> |
| regex | 2026.12.10 | Apache-2.0 AND CNRI-Python | <https://pypi.org/project/regex/2026.12.10/> |
| rich | 15.0.0 | MIT | <https://pypi.org/project/rich/15.0.0/> |
| safetensors | 0.8.0 | Apache-2.0 | <https://pypi.org/project/safetensors/0.8.0/> |
| sentencepiece | 0.2.3 | Apache-2.0 | <https://pypi.org/project/sentencepiece/0.2.3/> |
| shellingham | 1.5.4 | ISC | <https://pypi.org/project/shellingham/1.5.4/> |
| tiktoken | 0.14.0 | MIT | <https://pypi.org/project/tiktoken/0.14.0/> |
| tokenizers | 0.23.3 | Apache-2.0 | <https://pypi.org/project/tokenizers/0.23.3/> |
| tomlkit | 0.15.3 | MIT | <https://pypi.org/project/tomlkit/0.15.3/> |
| tqdm | 4.70.1 | MPL-2.0 AND MIT | <https://pypi.org/project/tqdm/4.70.1/> |
| transformers | 5.27.1 | Apache-2.0 | <https://pypi.org/project/transformers/5.27.1/> |
| truststore | 0.10.5 | MIT | <https://pypi.org/project/truststore/0.10.5/> |
| typer | 0.29.3 | MIT | <https://pypi.org/project/typer/0.29.3/> |
| typing-extensions | 4.16.0 | PSF-2.0 | <https://pypi.org/project/typing-extensions/4.16.0/> |
| typing-inspection | 0.4.5 | MIT | <https://pypi.org/project/typing-inspection/0.4.5/> |

Where a package declares a compound expression (for example `Apache-2.0 AND CNRI-Python`), the SPDX operators are PyPI's own.
The license text of every package is inside the app, in its own `*.dist-info/licenses/` folder. For the few packages whose wheel ships none
(kernels, mlx-whisper, sentencepiece, tokenizers) SkyWhisper adds the standard text of the license the package declares, in that same place.
