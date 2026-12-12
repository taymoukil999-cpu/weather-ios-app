#!/usr/bin/env python3
import gzip
import hashlib
import pathlib
import shutil
import subprocess
import sys


def digest(path, algorithm):
    hasher = hashlib.new(algorithm)
    with path.open("rb") as package_file:
        for chunk in iter(lambda: package_file.read(1024 * 1024), b""):
            hasher.update(chunk)
    return hasher.hexdigest()


def main():
    if len(sys.argv) != 3:
        raise SystemExit("usage: build_sileo_repo.py PACKAGE.deb OUTPUT_DIR")

    package = pathlib.Path(sys.argv[1])
    output = pathlib.Path(sys.argv[2])
    packages_dir = output / "debs"
    packages_dir.mkdir(parents=True, exist_ok=True)
    published_package = packages_dir / package.name
    shutil.copy2(package, published_package)

    control = subprocess.check_output(
        ["dpkg-deb", "--field", str(package)], text=True
    ).strip()
    package_entry = (
        f"{control}\n"
        f"Filename: debs/{published_package.name}\n"
        f"Size: {published_package.stat().st_size}\n"
        f"MD5sum: {digest(published_package, 'md5')}\n"
        f"SHA256: {digest(published_package, 'sha256')}\n\n"
    )
    packages_file = output / "Packages"
    packages_file.write_text(package_entry, encoding="utf-8")
    with packages_file.open("rb") as source, (output / "Packages.gz").open("wb") as target:
        with gzip.GzipFile(fileobj=target, mode="wb", mtime=0) as compressed:
            shutil.copyfileobj(source, compressed)

    indexed_files = [output / "Packages", output / "Packages.gz"]
    release = [
        "Origin: Weather",
        "Label: Weather",
        "Suite: stable",
        "Codename: ios",
        "Architectures: iphoneos-arm64",
        "Components: main",
        "Description: Weather app Sileo repository",
        "MD5Sum:",
    ]
    for path in indexed_files:
        release.append(
            f" {digest(path, 'md5')} {path.stat().st_size} {path.name}"
        )
    release.append("SHA256:")
    for path in indexed_files:
        release.append(
            f" {digest(path, 'sha256')} {path.stat().st_size} {path.name}"
        )
    (output / "Release").write_text("\n".join(release) + "\n", encoding="utf-8")
    (output / "index.html").write_text(
        "<!doctype html><html><head><meta charset=\"utf-8\">"
        "<title>Weather Sileo Repository</title></head><body>"
        "<h1>Weather Sileo Repository</h1>"
        "<p>Add this URL to Sileo: "
        "<code>https://taymoukil999-cpu.github.io/weather-ios-app/</code></p>"
        "</body></html>\n",
        encoding="utf-8",
    )


if __name__ == "__main__":
    main()
