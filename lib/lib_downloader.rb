# frozen_string_literal: true

require 'digest'
require 'fileutils'
require 'open3'
require 'rake'
require 'uri'

require_relative 'lib_downloader/version'

# Downloads the XCFrameworks a Libfile declares from a Google Artifact Registry generic
# repository and writes the XcodeGen template that links them. See README.md.
#
#   require 'lib_downloader'
#   LibDownloader.define_tasks          # defines `rake libs`
module LibDownloader
  extend Rake::DSL

  # Evaluates a Libfile: `source` sets the registry, `xcframework` adds a dependency.
  class Libfile
    Dependency = Struct.new(:name, :version)

    attr_reader :dependencies, :registry

    def initialize(path)
      @registry = {}
      @dependencies = []
      instance_eval(File.read(path), path)
      missing = %i[project location repository] - @registry.keys
      raise "#{path}: `source` is missing #{missing.join(', ')}" unless missing.empty?
    end

    def source(project:, location:, repository:)
      @registry = { project: project, location: location, repository: repository }
    end

    def xcframework(name, version)
      raise "Libfile: invalid name #{name.inspect}" unless name.to_s.match?(/\A[A-Za-z0-9_-]+\z/)
      raise "Libfile: invalid version #{version.inspect} for #{name}" unless version.to_s.match?(/\A[0-9A-Za-z.+-]+\z/)
      raise "Libfile: #{name} is declared twice" if @dependencies.any? { |d| d.name == name }

      @dependencies << Dependency.new(name, version)
    end
  end

  # Defines `rake libs`, which resolves `libfile` into `libs_dir` and writes
  # `<libs_dir>/libs.yml` with an XcodeGen target template named `template`.
  def self.define_tasks(libfile: 'Libfile', libs_dir: '.libs', template: 'LibFrameworks')
    desc "Download the XCFrameworks declared in the #{libfile} into #{libs_dir}/"
    task :libs do
      Resolver.new(libfile, libs_dir, template).run
    end
  end

  # Does the work behind `rake libs`.
  class Resolver
    include FileUtils

    AR_MAGIC = "!<arch>\n".b

    def initialize(libfile, libs_dir, template)
      @libfile = Libfile.new(libfile)
      @dir = libs_dir
      @template = template
    end

    def run
      registry = @libfile.registry
      mkdir_p(@dir)
      puts("➡️  Libs 📚 #{@libfile.dependencies.size} from #{registry[:project]}/#{registry[:repository]}")

      names = @libfile.dependencies.map(&:name)
      remove_undeclared(names)
      results = @libfile.dependencies.map { |dependency| fetch(registry, dependency) }
      write_spec(names)
      puts("   ✅ #{results.count(:downloaded)} downloaded, #{results.count(:cached)} up to date")
    end

    private

    def remove_undeclared(names)
      Dir["#{@dir}/*.xcframework"].each do |path|
        name = File.basename(path, '.xcframework')
        next if names.include?(name)

        puts("   🗑️  #{name} removed (not in the Libfile)")
        rm_rf([path, stamp(name)])
      end
    end

    def stamp(name)
      "#{@dir}/.#{name}.version"
    end

    def fetch(registry, dependency)
      name = dependency.name
      version = dependency.version
      framework = "#{@dir}/#{name}.xcframework"
      if Dir.exist?(framework) && File.exist?(stamp(name)) && File.read(stamp(name)).strip == version
        puts("   ✔️  #{name} #{version} (up to date)")
        return :cached
      end

      puts("   ⬇️  #{name} #{version}")
      zip = "#{name}-#{version}.xcframework.zip"
      download = "#{@dir}/.download-#{name}"
      rm_rf([framework, stamp(name), download])
      mkdir_p(download)
      [zip, "#{zip}.sha256"].each { |file| download_file(registry, dependency, file, download) }

      expected = File.read("#{download}/#{zip}.sha256").split.first
      actual = Digest::SHA256.file("#{download}/#{zip}").hexdigest
      raise "#{name} #{version}: checksum mismatch (expected #{expected}, got #{actual})" unless expected == actual

      system('unzip', '-q', "#{download}/#{zip}", '-d', @dir, exception: true)
      raise "#{zip} does not contain #{name}.xcframework" unless Dir.exist?(framework)

      rm_rf(download)
      File.write(stamp(name), "#{version}\n")
      :downloaded
    end

    # Downloads one file of a version with the registry's REST API and a bearer token, not with
    # `gcloud artifacts generic download`, so `gcloud auth print-access-token` is the only gcloud
    # command needed: a CI job can provide a stub `gcloud` that answers just that.
    def download_file(registry, dependency, file, destination)
      id = URI.encode_www_form_component("#{dependency.name}:#{dependency.version}:#{file}")
      url = "https://artifactregistry.googleapis.com/download/v1/projects/#{registry[:project]}" \
            "/locations/#{registry[:location]}/repositories/#{registry[:repository]}/files/#{id}:download?alt=media"
      # Arguments as an array, never a shell string: the names and versions come from the Libfile.
      # The header goes through stdin, so the token never shows in the process list.
      output, status = Open3.capture2e(
        'curl', '--fail', '--silent', '--show-error', '--location', '--retry', '3',
        '--header', '@-', '--output', "#{destination}/#{file}", url,
        stdin_data: "Authorization: Bearer #{access_token}\n"
      )
      return if status.success?

      raise "Could not download #{file}. Check that #{dependency.name} #{dependency.version} is published " \
            "and that you have roles/artifactregistry.reader on #{registry[:repository]}.\n#{output}"
    end

    # One token for the whole run, asked for only when something has to be downloaded.
    def access_token
      @access_token ||= begin
        raise '`gcloud` is required: brew install --cask gcloud-cli' unless system('which', 'gcloud', out: File::NULL)

        token, error, status = Open3.capture3('gcloud', 'auth', 'print-access-token')
        token = token.strip
        unless status.success? && !token.empty?
          raise "Could not get an access token from gcloud. Run `gcloud auth login`.\n#{error}"
        end

        token
      end
    end

    # A static framework is linked but not embedded. The binary says which it is: an ar
    # archive, possibly inside a fat (universal) wrapper, rather than a Mach-O dylib.
    #
    # The framework inside may be named differently from the XCFramework (a vendor's
    # libFoo.xcframework may hold Foo.framework), so it is looked up, not derived.
    def static?(name)
      framework = Dir["#{@dir}/#{name}.xcframework/*/*.framework"].first
      return false if framework.nil?

      binary = "#{framework}/#{File.basename(framework, '.framework')}"
      return false unless File.file?(binary)

      File.open(binary, 'rb') do |file|
        magic = file.read(8).to_s
        next true if magic == AR_MAGIC

        # Fat header: magic, arch count, then one entry per arch; read the first slice.
        offset = case magic[0, 4].unpack1('N')
                 when 0xCAFEBABE then file.read(20).unpack('N5')[2]
                 when 0xCAFEBABF then file.read(32).unpack('N2Q>')[2]
                 end
        next false if offset.nil?

        file.seek(offset)
        file.read(8) == AR_MAGIC
      end
    end

    def write_spec(names)
      static = names.select { |name| static?(name) }
      static.each { |name| puts("   🔗 #{name} is static: linked, not embedded") }
      frameworks = names.map do |name|
        "      - framework: #{@dir}/#{name}.xcframework\n        embed: #{!static.include?(name)}\n"
      end
      File.write("#{@dir}/libs.yml", <<~YAML)
        # GENERATED by `rake libs` from the Libfile — do not edit.
        targetTemplates:
          #{@template}:
            dependencies:#{frameworks.empty? ? " []\n" : "\n#{frameworks.join}"}#{resources_phase(static)}
      YAML
    end

    # A static framework's resource bundles aren't copied with it, so a build phase copies the
    # ones from the slice being built.
    def resources_phase(static)
      return '' if static.empty?

      script = "#{@dir}/copy-static-resources.sh"
      File.write(script, resources_script(static))
      chmod(0o755, script)
      <<~YAML.gsub(/^/, '    ')
        postCompileScripts:
          - name: Copy static library resources
            script: $SRCROOT/#{script}
            basedOnDependencyAnalysis: false
      YAML
    end

    def resources_script(names)
      <<~SH
        #!/usr/bin/env bash
        # GENERATED by `rake libs` — do not edit.
        set -euo pipefail

        libs="$SRCROOT/#{@dir}"
        destination="$TARGET_BUILD_DIR/$UNLOCALIZED_RESOURCES_FOLDER_PATH"
        case "$PLATFORM_NAME" in
          *simulator) want_simulator=1 ;;
          *)          want_simulator=0 ;;
        esac

        for name in #{names.join(' ')}; do
          slice=""
          for candidate in "$libs/$name.xcframework"/*/; do
            case "$(basename "$candidate")" in
              *-simulator) [[ $want_simulator == 1 ]] && slice="$candidate" ;;
              *)           [[ $want_simulator == 0 ]] && slice="$candidate" ;;
            esac
          done
          if [[ -z "$slice" ]]; then
            echo "error: $name.xcframework has no slice for $PLATFORM_NAME" >&2
            exit 1
          fi
          shopt -s nullglob
          for bundle in "$slice"/*.framework/*.bundle; do
            rsync -a --delete "$bundle" "$destination/"
          done
          shopt -u nullglob
        done
      SH
    end
  end
end
