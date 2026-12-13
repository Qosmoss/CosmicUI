# fixing an APK or JAR

Most device bugs are not in an APK. Try, in order:

1. **replace the file** with the target's stock copy (`<partition>/...` tree in a
   patch, or a `customize.sh` copy);
2. **change a prop** (`<partition>.prop` or `set_prop`);
3. **patch the code** (`smali/` diff or `smali_patch`).

Only use this guide for step 3. It walks through find → decode → edit → test →
ship.

## 1. get the tools

```
tools/fetch.sh
```

That puts the pinned Apktool and Uber APK Signer in `tools/bin/`. The build does
this automatically too; see `tools/README.md`.

## 2. find the file

Work against the tree the build actually patches. Before the patch stage that is
the donor rootfs; after it, the port:

```
workspace/firmwares/s23fe/rootfs/     # donor, as extracted
workspace/port/rootfs/                # donor after earlier patches
```

Partition paths mirror the rootfs: a framework jar is
`system/system/framework/services.jar`, a product app is
`product/app/Foo/Foo.apk`. The path you pass to `smali_patch` is relative to
`rootfs/`, so it includes the partition directory.

Find the APK/JAR and the class:

```
find workspace/port/rootfs -name '*.jar' -o -name '*.apk' | grep -i services
grep -rl "the log string you see in logcat" /tmp/dec/smali*   # after decoding
```

If you only have a logcat line, search for it as a `const-string` after decoding.
Obfuscated apps have short class names; follow the string or the caller.

## 3. decode

```
java -jar tools/bin/apktool.jar d -f \
    -o /tmp/dec/services.jar \
    workspace/port/rootfs/system/system/framework/services.jar
```

You get `smali/`, `smali_classes2/`, `res/`, `AndroidManifest.xml`, and the
apktool metadata. For a JAR there is usually just `smali*/`.

To browse Java instead of smali, open the same file in `jadx` if you have it.
Use jadx to find the class, apktool to make the actual edit.

## 4. make the change

Locate the method:

```
grep -rn "isAllowed" /tmp/dec/services.jar/smali*/ | head
```

A smali method line looks like:

```
.method public isAllowed()Z
```

The method signature you pass to `smali_patch` is exactly the text after
`.method` up to the closing paren and return type, e.g. `isAllowed()Z`. Include
parameters and the return type: `check(Ljava/lang/String;)V`.

### operations

| call | effect |
| --- | --- |
| `remove` | delete the whole `.smali` file |
| `null <method>` | replace a **void** method body with `return-void` |
| `strip <method>` | delete one method |
| `return <method> <value>` | make the method return a constant |
| `replace <method> <old> <new>` | replace one line, or a `const-string` inside the method |
| `replaceall <old> <new>` | literal replace in the whole file |

`remove` and `strip` refuse when something still references the class or method,
because the result would fail at runtime. Patch the callers too, or set
`SMALI_ALLOW_UNSAFE=1` when you have checked every reference yourself.

### from a patch module

Preferred: a diff. It is reviewable and survives review.

```
cd /tmp/dec/services.jar
git init -q
git add -A
git commit -qm base

# edit smali/... with your editor, or use apktool + smali_patch on a scratch copy

git diff --binary > /path/to/patches/<name>/smali/system/system/framework/services.jar/fix.patch
```

The patch module path is the on-disk rootfs path, not `/system/...`:

```
patches/<name>/smali/system/system/framework/services.jar/fix.patch
```

Small, stable edits can go in `customize.sh` instead:

```bash
smali_patch system/system/framework/services.jar \
    smali/com/android/server/foo/Bar.smali \
    return "isAllowed()Z" true
```

Both paths decode once per file, apply the edit, rebuild, and copy the result
back to the port. A diff is applied with `git apply`; `smali_patch` edits the
decoded tree directly.

## 5. test the rebuild before shipping

For a JAR:

```
java -jar tools/bin/apktool.jar b -f -o /tmp/services.jar /tmp/dec/services.jar
```

For an APK, build then sign:

```
java -jar tools/bin/apktool.jar b -f -o /tmp/app.apk /tmp/dec/app
java -jar tools/bin/uber-apk-signer.jar -a /tmp/app.apk --allowResign --overwrite
```

Check the artifact:

```
unzip -l /tmp/app.apk | head
unzip -p /tmp/services.jar classes.dex | strings | grep 'your new string'
```

Re-decode the result and confirm only your change is present. Then run the
module through the real pipeline:

```
./build.sh --check a55 s23fe     # structure and shell syntax
./build.sh a55 s23fe             # full build; needs root and firmware
```

## 6. failure table

| symptom | cause | fix |
| --- | --- | --- |
| `smali: method not found` | signature is wrong, or the method is in another `smali_classesN/` | copy the whole line after `.method`; check every `smali*/` |
| `smali: <op> made no change` | the `replace` text did not match | search for the exact line; `const-string` vs instruction line matters |
| `refusing to remove/strip` | the class or method is still called | patch the call site too, or verify manually and use `SMALI_ALLOW_UNSAFE=1` |
| apktool decode: `Could not decode arsc file` | apktool too old/new for this APK | update version/URL/checksum in `tools/tools.conf`, delete `tools/bin/*.jar`, re-fetch |
| apktool build: resource or manifest error | `res/` was edited without matching resources | revert the `res/` edit; prefer smali for behavior changes |
| APK crashes only after patching | it checks its own signature | do not resign this APK; copy a stock APK, or patch the signature check in the code that enforces it |
| JAR fails verification / `VerifyError` | a removed class or method is still referenced | revert the `remove`/`strip`; the guard exists for this |
| app is missing after build | wrong partition path or wrong APK split | verify the path in `workspace/port/rootfs/...`; patch the base APK, not a config split |
| change works in the decoded tree but not on device | an earlier/later patch overwrote the file | check `PATCHES` order; later modules win |
| `apk: could not sign` | APK has an unsupported signature/alignment | run the signer by hand to see its message; update the signer in `tools/tools.conf` |

## rules of thumb

- Change as little as possible; one behavior per patch.
- Prefer copying a target stock file over patching code.
- Keep the diff in `smali/`; keep logic in `customize.sh`.
- A rebuilt APK loses the OEM signature. That is fine for most system apps,
  not for anything that verifies its signer.
- Re-check the patch after a base update: a no-op `replace` fails loudly, which
  is intentional.
