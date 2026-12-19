"""Project-scoped credentials for the campaign operator; never source a key file.

Only OPENAI_API_KEY and OLLAMA_API_KEY can be requested. Nonempty
NIMAGENT_<name> / NIMAGENTLIBRARY_<name> variables take precedence; unscoped
environment variables are deliberately ignored. Missing values come from one
exact, case-insensitive ``nimagent`` or ``nimagentlibrary`` section in .yek.

Supported section headers are a bare name, [name], or # name (a final colon,
including a space before it, is allowed on bare/comment names). Empty unknown
NAME= declarations are section boundaries, as in Omnitest Markdown keys. The next header always ends the section, even
when it names another project. A nonempty comment that is not a simple header
also ends selection: guessing whether it names another project is unsafe.
Blank lines and punctuation-only comment separators do not end selection.
Within an exact section, the explicit case-insensitive OPENAI_API_KEY,
OLLAMA_API_KEY, openai_key and ollama_key labels accept =, : or whitespace as
separator. Assignments may start with ``export``; quoted values are literal, with no
interpolation or escape processing. A trailing whitespace-separated # comment
is allowed. Duplicate target sections/assignments and malformed target values
are errors. These are supported formats, not a claim about a particular VPS.

The file is read only when a requested value is missing from scoped environment
variables. On POSIX it must be a regular, non-symlink file owned by the current
user with no group/other permission bits. This module never writes credentials,
prompts, performs network requests, or loads credentials on import.
An explicit allow_shared_file option waives only owner/mode checks, retaining
regular-file, no-symlink, size and exact-project-section checks. It never chmods.
"""

from collections.abc import Iterable, Mapping
import os
from pathlib import Path
import re
import stat
from types import MappingProxyType


DEFAULT_KEY_FILE = Path("/home/work/.sec/.yek")
ALLOWED_KEYS = frozenset(("OPENAI_API_KEY", "OLLAMA_API_KEY"))
PROJECT_NAMES = frozenset(("nimagent", "nimagentlibrary"))
MAX_KEY_FILE_BYTES = 1024 * 1024
_NAME = re.compile(r"[A-Za-z][A-Za-z0-9_.-]*")
_KEY_LABELS = {"openai_api_key": "OPENAI_API_KEY", "openai_key": "OPENAI_API_KEY",
               "ollama_api_key": "OLLAMA_API_KEY", "ollama_key": "OLLAMA_API_KEY"}
_KEY_LINE = re.compile(r"(?:export[ \t]+)?(openai_api_key|ollama_api_key|openai_key|ollama_key)"
                       r"(?:[ \t]*[=:][ \t]*|[ \t]+)(.*)", re.IGNORECASE)
_ASSIGNMENT = re.compile(r"(?:export[ \t]+)?([A-Za-z_][A-Za-z0-9_]*)[ \t]*=(.*)")
_SEPARATOR = frozenset("#-=_* ")


class CredentialError(ValueError):
    """A validation error whose message never includes a credential value."""


class ProjectCredentials(Mapping[str, str]):
    """Requested values with safe display and separate, nonsecret provenance.

Use this mapping only when constructing a provider subprocess environment.
Explicitly converting it to a dict exposes the values; reports should instead
use ``sources``. Python strings are not a zeroizing secret-memory container.
"""

    __slots__ = ("_values", "_sources")

    def __init__(self, values: Mapping[str, str], sources: Mapping[str, str]):
        self._values = dict(values)
        self._sources = MappingProxyType(dict(sources))

    @property
    def sources(self) -> Mapping[str, str]:
        return self._sources

    def __getitem__(self, key: str) -> str:
        return self._values[key]

    def __iter__(self):
        return iter(self._values)

    def __len__(self) -> int:
        return len(self._values)

    def __repr__(self) -> str:
        return f"ProjectCredentials(keys={list(self)}, sources={dict(self.sources)!r})"


def sanitized_environment(environ: Mapping[str, str] | None = None) -> dict[str, str]:
    """Return a small tool environment, excluding credentials and injected options.

Callers may set an isolated HOME/TMPDIR after this call. This is environment
filtering, not a filesystem sandbox or a network-denial boundary. In particular,
proxy credentials, Git config/askpass, Python hooks and dynamic loader variables
are not inherited. Campaign-specific test settings must be added explicitly.
"""
    source = os.environ if environ is None else environ
    allowed = (
        "PATH", "HOME", "TMPDIR", "TMP", "TEMP", "LANG", "LC_ALL", "LC_CTYPE",
        "SYSTEMROOT", "SystemRoot", "WINDIR", "COMSPEC", "PATHEXT",
        "USERPROFILE", "HOMEDRIVE", "HOMEPATH",
    )
    clean = {name: source[name] for name in allowed if name in source}
    clean.update(CCACHE_DISABLE="1", GIT_TERMINAL_PROMPT="0")
    return clean


def _validate_value(value: str, name: str, location: str) -> str:
    if not isinstance(value, str) or not value.strip() or any(c in value for c in "\x00\r\n"):
        raise CredentialError(f"Invalid or empty {name} in {location}")
    return value


def _literal_value(raw: str, name: str, line: int) -> str:
    raw = raw.strip()
    location = f"project section at line {line}"
    if raw.startswith(("'", '"')):
        quote = raw[0]
        end = raw.find(quote, 1)
        if end < 0:
            raise CredentialError(f"Unterminated quoted {name} in {location}")
        suffix = raw[end + 1:]
        if suffix and (not suffix[0].isspace() or not suffix.strip().startswith("#")):
            raise CredentialError(f"Unexpected text after {name} in {location}")
        value = raw[1:end]
    else:
        value = re.split(r"\s+#", raw, maxsplit=1)[0].rstrip()
        if any(c.isspace() for c in value) or "'" in value or '"' in value:
            raise CredentialError(f"Quote literal {name} containing whitespace in {location}")
    return _validate_value(value, name, location)


def _parse_project(text: str) -> tuple[dict[str, str], str]:
    values: dict[str, str] = {}
    selected = ""
    active = False
    for number, line in enumerate(text.splitlines(), 1):
        line = line.strip()
        if not line:
            continue
        key_line = _KEY_LINE.fullmatch(line)
        if key_line:
            label, raw = key_line.groups()
            name = _KEY_LABELS[label.lower()]
            if active:
                if name in values:
                    raise CredentialError(f"Duplicate {name} in project section at line {number}")
                values[name] = _literal_value(raw, name, number)
            continue

        assignment = _ASSIGNMENT.fullmatch(line)
        if assignment:
            name, raw = assignment.groups()
            if raw.strip():
                continue
            # Omnitest accepts NAME= as a heading. An empty unknown
            # assignment is ambiguous, so end the old section, never
            # attribute following provider values to the previous project.
            header = name
        else:
            header = line
        if line.startswith("#"):
            header = line.lstrip("#").strip()
            if not header or set(header) <= _SEPARATOR:
                continue
            # Unrecognized comments may be multi-word project headings. Never
            # attribute a following assignment to the preceding project.
            if not _NAME.fullmatch(header.removesuffix(":").rstrip()):
                active = False
                continue
        elif line.startswith("[") and line.endswith("]"):
            header = line[1:-1].strip()
        elif not _NAME.fullmatch(header.removesuffix(":").rstrip()):
            if active:
                raise CredentialError(f"Unsupported project-section syntax at line {number}")
            continue

        normalized = header.removesuffix(":").rstrip().lower()
        active = normalized in PROJECT_NAMES
        if active:
            if selected:
                raise CredentialError(f"Multiple NimAgent project sections (line {number})")
            selected = normalized
    if not selected:
        raise CredentialError("No exact nimagent or nimagentlibrary section in credential file")
    return values, selected


def _read_private_file(path: Path, *, allow_shared_file: bool = False) -> str:
    flags = os.O_RDONLY | getattr(os, "O_CLOEXEC", 0) | getattr(os, "O_NONBLOCK", 0)
    if hasattr(os, "O_NOFOLLOW"):
        flags |= os.O_NOFOLLOW
    else:
        # The operator's supported host is Linux; this prevents an accidental
        # symlink follow on other hosts but does not claim race-free Windows ACLs.
        if path.is_symlink():
            raise CredentialError("Credential file must not be a symlink")
    try:
        fd = os.open(path, flags)
    except OSError:
        raise CredentialError("Credential file is missing or cannot be opened safely") from None
    try:
        info = os.fstat(fd)
        if not stat.S_ISREG(info.st_mode):
            raise CredentialError("Credential file must be a regular file")
        if os.name == "posix" and not allow_shared_file:
            if info.st_uid != os.getuid() or stat.S_IMODE(info.st_mode) & 0o077:
                raise CredentialError("Credential file must be owner-only (0600 or 0400)")
        if info.st_size > MAX_KEY_FILE_BYTES:
            raise CredentialError("Credential file exceeds size limit")
        with os.fdopen(fd, "rb", closefd=False) as stream:
            data = stream.read(MAX_KEY_FILE_BYTES + 1)
        if len(data) > MAX_KEY_FILE_BYTES:
            raise CredentialError("Credential file exceeds size limit")
        try:
            return data.decode("utf-8-sig")
        except UnicodeError:
            raise CredentialError("Credential file must contain UTF-8 text") from None
    except OSError:
        raise CredentialError("Credential file could not be read safely") from None
    finally:
        os.close(fd)


def load_credentials(required: Iterable[str], *, environ: Mapping[str, str] | None = None,
                     key_file: Path | str = DEFAULT_KEY_FILE,
                     allow_shared_file: bool = False) -> ProjectCredentials:
    """Resolve only requested provider names from the explicit project scope.

    An empty request performs no credential-file I/O. Conflicting project alias
    environment variables are rejected; equal aliases are allowed. The generic
    OPENAI_API_KEY and OLLAMA_API_KEY are never selected as a fallback.
    """
    if isinstance(required, str):
        raise CredentialError("Required credentials must be a sequence of provider key names")
    names = tuple(dict.fromkeys(required))
    if any(name not in ALLOWED_KEYS for name in names):
        raise CredentialError("Only OPENAI_API_KEY and OLLAMA_API_KEY are supported")
    source = os.environ if environ is None else environ
    values: dict[str, str] = {}
    sources: dict[str, str] = {}
    for name in names:
        aliases = (f"NIMAGENT_{name}", f"NIMAGENTLIBRARY_{name}")
        found = [(alias, source[alias]) for alias in aliases
                 if alias in source and source[alias] != ""]
        if found:
            checked = [_validate_value(value, name, f"environment {alias}")
                       for alias, value in found]
            if len(set(checked)) > 1:
                raise CredentialError(f"Conflicting project environment values for {name}")
            values[name] = checked[0]
            sources[name] = "environment:" + "+".join(alias for alias, _ in found)
    missing = tuple(name for name in names if name not in values)
    if missing:
        from_file, section = _parse_project(_read_private_file(Path(key_file), allow_shared_file=allow_shared_file))
        for name in missing:
            if name not in from_file:
                raise CredentialError(f"Missing {name} in NimAgent project section")
            values[name] = from_file[name]
            sources[name] = f"file:{section}"
    return ProjectCredentials({name: values[name] for name in names}, sources)

