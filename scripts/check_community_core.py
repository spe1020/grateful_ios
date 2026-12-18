#!/usr/bin/env python3
"""Proves CommunityCore can't reach the journal, an account, a key, files or a
log, and that it uses the network in one file only (Audit P6, U9; plan C17).
Run after `swift build`.

Usage: scripts/check_community_core.py [build folder, default .build/debug]

1. Its only package dependency is NostrCore.
2. Its source imports only Foundation and NostrCore, and has no `#if`, which
   could hide code from this build. Only RelaySocket.swift names URLSession.
3. Everything its compiled code calls outside itself is on the lists below.
   They say what's allowed, not what's forbidden, so any new call fails until
   someone reviews it and adds it here. The network calls on them are the ones
   needed to open a web socket, send text, receive and close: no plain web
   requests, cookies, stored passwords or files.

The Swift standard library is allowed as a whole, because a list of its calls
changes with every compiler. It has no file, network or key code; the few ways
it can print are refused.
"""
import json
import pathlib
import re
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
SOURCE = ROOT / "Sources/CommunityCore"

# Calls into NostrCore, Foundation and their extensions: exact names, without
# the argument types, which differ between SDKs.
ALLOWED_SWIFT = {
    # Public event data, public keys as text, and public addresses.
    "NostrCore.NostrEvent.isValid.getter",
    "NostrCore.NostrEvent.tagValue",
    "NostrCore.NostrReference.init(bech32:)",
    "static NostrCore.NostrReference.__derived_enum_equals",
    "static NostrCore.NostrKeys.data(hex:)",
    "static NostrCore.NostrKeys.npub",
    # Reading a link's parts. None of these opens anything.
    "Foundation.URL.init(string:)",
    "Foundation.URL.absoluteString.getter",
    "static Foundation.URL.== infix",
    "Foundation.URLComponents.init(string:)",
    "Foundation.URLComponents.scheme.getter",
    "Foundation.URLComponents.encodedHost.getter",
    "Foundation.URLComponents.percentEncodedUser.getter",
    "Foundation.URLComponents.percentEncodedPassword.getter",
    # Searching and trimming text.
    "static Foundation.CharacterSet.whitespaces.getter",
    "static Foundation.CharacterSet.whitespacesAndNewlines.getter",
    "(extension in Foundation):Swift.StringProtocol.contains",
    "(extension in Foundation):Swift.StringProtocol.range(of:options:range:locale:)",
    "(extension in Foundation):Swift.StringProtocol.trimmingCharacters(in:)",
    "(extension in Foundation):Swift.Range.init(in:)",
    "(extension in Foundation):__C._NSRange.init(in:)",
    "Foundation.NSNotFound.getter",
    # Passing text and results to NSRegularExpression and back.
    "(extension in Foundation):Swift.String._bridgeToObjectiveC",
    "static (extension in Foundation):Swift.Array._unconditionallyBridgeFromObjectiveC",
    "Foundation._convertNSErrorToError",
    # Relay messages to and from JSON text, in memory.
    "dispatch thunk of Foundation.JSONDecoder.decode(from:)",
    "Foundation.JSONDecoder.__allocating_init",
    "dispatch thunk of Foundation.JSONEncoder.encode",
    "Foundation.JSONEncoder.__allocating_init",
    "Foundation.Data.init",
    "Foundation.Data._Representation.init",
    "Foundation.__DataStorage._deallocator.getter",
    "Foundation.__DataStorage._bytes.getter",
    "Foundation.__DataStorage._length.getter",
    "Foundation.__DataStorage._offset.getter",
    # The web socket (RelaySocket.swift only, see NETWORK_FILE).
    "Foundation.URL._bridgeToObjectiveC",
    "(extension in Foundation):__C.NSURLSessionWebSocketTask.send(completionHandler:)",
    "(extension in Foundation):__C.NSURLSessionWebSocketTask.receive(completionHandler:)",
}

# Compared whole, because a shortened name would also match other cases.
ALLOWED_EXACT = {
    "enum case for (extension in Foundation):__C.NSURLSessionWebSocketTask.Message.string("
    "(extension in Foundation):__C.NSURLSessionWebSocketTask.Message.Type) -> (Swift.String) -> "
    "(extension in Foundation):__C.NSURLSessionWebSocketTask.Message",
}

# Types whose descriptions may be used. Calls on them still need the list above.
ALLOWED_TYPES = {
    "NostrCore.NostrEvent", "NostrCore.NostrReference",
    "Foundation.URL", "Foundation.URLComponents", "Foundation.CharacterSet", "Foundation.Locale",
    "Foundation.Data", "Foundation.Data._Representation", "Foundation.JSONDecoder", "Foundation.JSONEncoder",
    "(extension in Foundation):__C.NSURLSessionWebSocketTask.Message",
}

# The one source file that may name the network.
NETWORK_FILE = "Reading/RelaySocket.swift"
NETWORK_NAME = re.compile(r"URLSession|URLRequest|URLProtocol|NWConnection|CFNetwork|CFStream|NSStream|InputStream|OutputStream")

ALLOWED_C = {
    "_OBJC_CLASS_$_NSRegularExpression", "_OBJC_CLASS_$_NSTextCheckingResult",
    "_objc_msgSend$initWithPattern:options:error:", "_objc_msgSend$matchesInString:options:range:",
    "_objc_msgSend$range", "_objc_msgSend$rangeAtIndex:",
    # The web socket (RelaySocket.swift only). The session is always the
    # ephemeral kind, which stores nothing.
    "_OBJC_CLASS_$_NSURLSession", "_OBJC_CLASS_$_NSURLSessionConfiguration",
    "_objc_msgSend$ephemeralSessionConfiguration", "_objc_msgSend$sessionWithConfiguration:",
    "_objc_msgSend$webSocketTaskWithURL:", "_objc_msgSend$setMaximumMessageSize:",
    "_objc_msgSend$resume", "_objc_msgSend$cancelWithCloseCode:reason:",
    # The base class of Swift's own classes and actors.
    "_OBJC_CLASS_$__TtCs12_SwiftObject", "_OBJC_METACLASS_$__TtCs12_SwiftObject", "__objc_empty_cache",
    # Memory and the Objective-C runtime.
    "_memcpy", "_memmove", "_memset", "_bzero", "___chkstk_darwin", "___stack_chk_fail", "___stack_chk_guard",
    "_objc_allocWithZone", "_objc_opt_self", "_objc_release", "_objc_retain",
    "_objc_retainAutoreleasedReturnValue", "_objc_retainAutoreleaseReturnValue", "_objc_autoreleaseReturnValue",
    # The Swift runtime's shared empty collections: data, not calls.
    "__swiftEmptyArrayStorage", "__swiftEmptyDictionarySingleton", "__swiftEmptySetSingleton",
}
# The Swift runtime, and the markers that name libraries to link. Not
# `_swift_stdlib_…`, which includes reading and printing.
ALLOWED_C_PATTERN = re.compile(r"_swift_(?!stdlib_)[A-Za-z0-9]+"
                               # Tasks, actors and async calls.
                               r"|_swift_(?:task|taskGroup|continuation|defaultActor|asyncLet)_\w+|__swift_FORCE_LOAD_\$_swift\w+")

# Standard library calls that print, read the terminal, or put text that isn't
# a fixed message into a crash log.
REFUSED_STDLIB = re.compile(
    r"Swift\.(_?print|_?debugPrint|_?dump|readLine|CommandLine|_Stdout)\w*\b"
    r"|Swift\.(_assertionFailure|_fatalErrorMessage)\(_: Swift\.StaticString, _: Swift\.String,")

DESCRIPTION = re.compile(
    r"(?:nominal type descriptor|type metadata|type metadata accessor|protocol conformance descriptor"
    r"|protocol witness table|value witness table|associated type descriptor|metaclass)"
    r" for ((?:\(extension in Foundation\):)?[\w.]+)(?: : ([\w.]+) in \w+)?")


def run(*command, **options):
    return subprocess.run(command, check=True, capture_output=True, text=True, cwd=ROOT, **options).stdout


def without_brackets(text, opening, closing):
    out, depth = "", 0
    for i, c in enumerate(text):
        if c == opening:
            depth += 1
        elif c == closing and text[i - 1] != "-":
            depth -= 1
        elif depth == 0:
            out += c
    return out


def short_name(symbol):
    """`A.f<T>(of: X, in: Y) -> Z` becomes `A.f(of:in:)`."""
    prefix = ""
    for start in ("static ", "(extension in Foundation):", "(extension in NostrCore):"):
        if symbol.startswith(start):
            prefix, symbol = prefix + start, symbol[len(start):]
    symbol = re.sub(r"(?<= infix)<.*", "", symbol)
    if " infix" not in symbol:
        symbol = without_brackets(symbol, "<", ">")
    head, bracket, rest = symbol.partition("(")
    labels = ""
    if bracket and " infix" not in head:
        depth, arguments = 1, ""
        for c in rest:
            depth += (c in "([") - (c in ")]")
            if depth == 0:
                break
            arguments += c if depth == 1 else ""
        names = re.findall(r"(?:^|, )(\w+):", arguments)
        labels = "".join(f"{n}:" for n in names if n != "_")
        labels = f"({labels})" if labels else ""
    return prefix + re.split(r" : | -> ", head)[0].strip() + labels


def is_standard_library(symbol):
    """True when every name in the symbol belongs to Swift itself."""
    if re.search(r"extension in (?!Swift\))", symbol) or re.search(r" in (?!Swift\b)\w+$", symbol):
        return False
    roots = set(re.findall(r"(?<![\w.])([A-Za-z_]\w*)\.", symbol))
    return all(r in ("Swift", "Builtin") or re.fullmatch(r"[A-Z]\d*", r) for r in roots)


def is_allowed(raw, symbol):
    if not raw.startswith("_$s"):
        return raw in ALLOWED_C or ALLOWED_C_PATTERN.fullmatch(raw) is not None
    if REFUSED_STDLIB.search(symbol):
        return False
    if is_standard_library(symbol):
        return True
    described = DESCRIPTION.fullmatch(symbol)
    if described:
        conformance = described.group(2)
        return described.group(1) in ALLOWED_TYPES and (conformance is None or conformance.startswith("Swift."))
    return symbol in ALLOWED_EXACT or short_name(symbol) in ALLOWED_SWIFT


def main():
    build = pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else ROOT / ".build/debug")
    problems = []

    package = json.loads(run("swift", "package", "describe", "--type", "json"))
    target = next(t for t in package["targets"] if t["name"] == "CommunityCore")
    dependencies = target.get("target_dependencies", []) + target.get("product_dependencies", [])
    if dependencies != ["NostrCore"]:
        problems.append(f"it must depend on NostrCore only, not {dependencies}")

    files = sorted(SOURCE.rglob("*.swift"))
    for file in files:
        for number, line in enumerate(file.read_text().splitlines(), 1):
            where = f"{file.relative_to(ROOT)}:{number}: {line.strip()}"
            if re.search(r"(^|\W)import\s", line) and line not in ("import Foundation", "import NostrCore"):
                problems.append(f"import not allowed: {where}")
            if re.match(r"\s*#\s*(if|elseif|else)\b", line):
                problems.append(f"conditional code could hide a call from this check: {where}")
            if NETWORK_NAME.search(line) and file != SOURCE / NETWORK_FILE:
                problems.append(f"only {NETWORK_FILE} may use the network: {where}")

    merged = build / "CommunityCore.o"  # Xcode 27: one file for the module
    objects = [merged] if merged.exists() else sorted((build / "CommunityCore.build").glob("*.o"))
    if not objects or (objects != [merged] and len(objects) < len(files)):
        sys.exit(f"FAIL: {len(objects)} compiled files for {len(files)} source files in {build}. Run swift build first.")
    newest = max(f.stat().st_mtime for f in files)
    if max(o.stat().st_mtime for o in objects) < newest:
        sys.exit("FAIL: the compiled code is older than the source. Run swift build first.")

    def names(flag):
        lines = run("nm", flag, "-j", *map(str, objects)).splitlines()
        return {l for l in lines if l.startswith("_")}

    raw = sorted(names("-u") - names("-U"))
    symbols = run("xcrun", "swift-demangle", input="\n".join(raw)).splitlines()
    if len(raw) != len(symbols):
        sys.exit("FAIL: couldn't read the compiled code's calls")
    refused = [s for r, s in zip(raw, symbols) if not is_allowed(r, s)]
    problems += [f"call not on the list: {s}" for s in refused]

    # Without this, an empty or stripped build would pass.
    if "NostrCore.NostrEvent.isValid.getter" not in map(short_name, symbols):
        problems.append("the signature check isn't found, so this check proves nothing")

    for problem in problems:
        print("FAIL:", problem)
    if problems:
        sys.exit(1)
    print(f"PASS: all {len(symbols)} names CommunityCore uses from outside are allowed")


main()
