"""Provision the x64 native user-mode client. Never runs a driver installer."""
import hashlib
import io
import os
from pathlib import Path
import struct
import sys
import tempfile
import urllib.request
import zipfile

VERSION = "1.21.256"
PACKAGE = f"Nefarius.ViGEm.Client.{VERSION}.nupkg"
URI = f"https://api.nuget.org/v3-flatcontainer/nefarius.vigem.client/{VERSION}/{PACKAGE.lower()}"
ARCHIVE_SHA256 = "ff460031b33e0882cd1166fe2d072d0fe97578480c61ed85dccfa6c930fdb55e"
# The repository-signed NuGet package embeds the C library as an uncompressed
# Costura resource. Pin its hash independently. Do not load the managed DLL.
CLIENT_SHA256 = "00303f99e1968d523fbd08a7c691d60d145b7335059ec593947841d124c10875"
LENGTH = 141312


def directory():
    return Path(os.environ["LOCALAPPDATA"]) / "MHWIAutoBot"


def checked(data, digest):
    if hashlib.sha256(data).hexdigest() != digest:
        raise ValueError("ViGEm client integrity check failed")
    return data


def unpack(data):
    with zipfile.ZipFile(io.BytesIO(checked(data, ARCHIVE_SHA256))) as z:
        dll = z.read("lib/netstandard2.0/Nefarius.ViGEm.Client.dll")
    header = struct.pack("<I", LENGTH) + b"MZ"
    if dll.count(header) != 1:
        raise ValueError("Unexpected client resource layout")
    start = dll.index(header) + 4
    return checked(dll[start:start + LENGTH], CLIENT_SHA256)


def client_path():
    if sys.platform != "win32" or struct.calcsize("P") != 8:
        raise OSError("Xbox output requires Windows x64 and 64-bit Python")
    path = directory() / "ViGEmClient" / VERSION / "x64" / "ViGEmClient.dll"
    if not path.is_file():
        raise FileNotFoundError("Run python gamepad_runtime.py to install the local Xbox client first.")
    checked(path.read_bytes(), CLIENT_SHA256)
    return path


def install():
    if sys.platform != "win32" or struct.calcsize("P") != 8:
        raise OSError("Xbox output requires Windows x64 and 64-bit Python")
    archive = directory() / "Packages" / PACKAGE
    if archive.exists():
        data = archive.read_bytes()
    else:
        with urllib.request.urlopen(URI, timeout=30) as request:
            data = request.read(2_000_000)
    binary = unpack(data)
    path = directory() / "ViGEmClient" / VERSION / "x64" / "ViGEmClient.dll"
    path.parent.mkdir(parents=True, exist_ok=True)
    if not path.is_file() or path.read_bytes() != binary:
        with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as f:
            f.write(binary)
        os.replace(f.name, path)
    return client_path()


if __name__ == "__main__":
    print(install())
