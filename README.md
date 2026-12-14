# lib-downloader

Consume prebuilt **XCFrameworks** from a **Google Artifact Registry** generic repository in an
iOS app generated with [XcodeGen](https://github.com/yonaskolb/XcodeGen), instead of building
them from source.

The app lists its libraries in a `Libfile`. `rake libs` downloads them, verifies their checksums
and writes an XcodeGen target template that links them:

- **dynamic** frameworks are linked and embedded;
- **static** frameworks are linked but not embedded, and their resource bundles are copied into
  the app by a generated build phase. Without it, the first `Bundle.module` access would crash.

## Requirements

- Ruby 2.7 or later, and Rake.
- `curl` and `unzip`.
- The [`gcloud` CLI](https://cloud.google.com/sdk/docs/install) (`brew install --cask gcloud-cli`),
  logged in with `gcloud auth login`, and `roles/artifactregistry.reader` on the repository.

## Installation

Add the gem to the app's `Gemfile`:

```ruby
gem 'lib_downloader', git: 'https://github.com/hyperdevs-team/lib-downloader', tag: 'v1.0.0'
```

## Set up an app

In the app's `Rakefile`:

```ruby
require 'lib_downloader'
LibDownloader.define_tasks   # defines `rake libs`

task generate_project: :libs do
  sh('xcodegen generate')
end
```

`define_tasks` takes `libfile:` (default `Libfile`), `libs_dir:` (default `.libs`) and
`template:` (default `LibFrameworks`).

In the XcodeGen specs, include the generated file and apply the template to the app target:

```yaml
# project.yml
include:
  - path: .libs/libs.yml
    relativePaths: false

targets:
  MyApp:
    templates:
      - LibFrameworks
```

Add `.libs/` to `.gitignore`.

Run `rake generate_project`, not `xcodegen` alone: the specs include `.libs/libs.yml`, which only
exists after `rake libs`.

## The `Libfile`

```ruby
source project: 'my-gcp-project',
       location: 'europe',
       repository: 'xcframeworks'

xcframework 'MyKit', '1.0.0'
xcframework 'OtherKit', '4.0.1'
```

- **Add** a library with an `xcframework` line: its package name in the registry and an exact
  version.
- **Upgrade** it by changing the version. Each library has a version marker in `.libs/`, so
  `rake libs` only downloads what changed.
- **Remove** it by deleting the line: the next `rake libs` deletes the binary.

## Publishing a library

`rake libs` expects each version of a package in the generic repository to hold two files:

| File | Contents |
| --- | --- |
| `<Name>-<version>.xcframework.zip` | A zip with `<Name>.xcframework` at its root |
| `<Name>-<version>.xcframework.zip.sha256` | The zip's SHA-256, as `shasum -a 256` prints it |

For example:

```sh
zip -qry "MyKit-1.0.0.xcframework.zip" MyKit.xcframework
shasum -a 256 "MyKit-1.0.0.xcframework.zip" > "MyKit-1.0.0.xcframework.zip.sha256"
for file in MyKit-1.0.0.xcframework.zip MyKit-1.0.0.xcframework.zip.sha256; do
  gcloud artifacts generic upload --project=my-gcp-project --location=europe \
    --repository=xcframeworks --package=MyKit --version=1.0.0 --source="$file"
done
```

The framework inside the XCFramework may have a different name (`libFoo.xcframework` holding
`Foo.framework`): it is looked up, not derived from the XCFramework's name.

## What `rake libs` does

1. Downloads the zip and its `.sha256` from the registry's REST API with `curl`, using the token
   from `gcloud auth print-access-token`. It checks the zip against the checksum and unpacks it
   into `.libs/<Name>.xcframework`. That is the only `gcloud` command it runs, so in CI a stub
   `gcloud` that prints a token (for example, one from workload identity federation) is enough.
2. Writes `.libs/libs.yml`, an XcodeGen target template with one `framework:` dependency per
   library.
3. Reads each binary to tell a static archive from a dylib (thin or fat), and for the static ones
   writes `.libs/copy-static-resources.sh` and adds it as a post-compile script.

## Libraries with dependencies

An XCFramework does not bring its dependencies. Read the library's `Package.swift` and declare in
the app's specs, at the same exact version, what it can't resolve on its own: the symbols a static
archive leaves undefined, and the dynamic or binary frameworks it loads at runtime.

## Development

```sh
bundle install
bundle exec rake        # RuboCop and the tests
```

## License

lib-downloader is available under the [Apache License 2.0](LICENSE).
