# frozen_string_literal: true

$LOAD_PATH.unshift(File.expand_path('../lib', __dir__))

require 'digest'
require 'fileutils'
require 'minitest/autorun'
require 'tmpdir'
require 'yaml'
require 'lib_downloader'

# A Resolver that copies the files from a local folder instead of calling the registry.
class FakeResolver < LibDownloader::Resolver
  attr_accessor :store

  def downloads
    @downloads ||= []
  end

  private

  def download_file(_registry, _dependency, file, destination)
    downloads << file
    source = File.join(store, file)
    raise "Could not download #{file}" unless File.exist?(source)

    FileUtils.cp(source, File.join(destination, file))
  end
end

# Publishes XCFramework zips to a fake registry and runs the resolver against them.
module Fixtures
  AR = "!<arch>\n".b
  MACHO64 = [0xFEEDFACF].pack('V')
  FAT_OFFSET = 64

  def setup
    @root = Dir.mktmpdir('lib_downloader')
    @store = File.join(@root, 'store')
    FileUtils.mkdir_p(@store)
    @pwd = Dir.pwd
    Dir.chdir(@root)
  end

  def teardown
    Dir.chdir(@pwd)
    FileUtils.rm_rf(@root)
  end

  def libfile(*dependencies)
    lines = dependencies.map { |name, version| "xcframework '#{name}', '#{version}'" }
    File.write('Libfile', <<~RUBY)
      source project: 'my-project', location: 'europe', repository: 'xcframeworks'
      #{lines.join("\n")}
    RUBY
  end

  # Publishes <name>-<version>.xcframework.zip and its .sha256. `binary` is one of :dylib, :ar,
  # :fat32_ar, :fat64_ar, :fat_dylib or nil (no binary in the framework).
  def publish(name, version, binary: :dylib, framework: name, bundles: [], checksum: nil, contents: name)
    build = File.join(@root, 'build', "#{name}-#{version}")
    FileUtils.rm_rf(build)
    %w[ios-arm64 ios-arm64_x86_64-simulator].each do |slice|
      dir = File.join(build, "#{contents}.xcframework", slice, "#{framework}.framework")
      FileUtils.mkdir_p(dir)
      File.binwrite(File.join(dir, framework), binary_bytes(binary)) if binary
      bundles.each { |bundle| FileUtils.mkdir_p(File.join(dir, "#{bundle}.bundle")) }
    end
    zip = File.join(@store, "#{name}-#{version}.xcframework.zip")
    FileUtils.rm_f(zip)
    system('zip', '-qr', zip, "#{contents}.xcframework", chdir: build, exception: true)
    File.write("#{zip}.sha256", "#{checksum || Digest::SHA256.file(zip).hexdigest}  #{File.basename(zip)}\n")
  end

  def resolve
    resolver = FakeResolver.new('Libfile', '.libs', 'LibFrameworks')
    resolver.store = @store
    capture_io { resolver.run }
    resolver
  end

  def template
    YAML.safe_load(File.read('.libs/libs.yml'))['targetTemplates']['LibFrameworks']
  end

  def embedded
    template['dependencies'].to_h do |dependency|
      [File.basename(dependency['framework'], '.xcframework'), dependency['embed']]
    end
  end

  private

  def binary_bytes(kind)
    case kind
    when :dylib then MACHO64 + ("\0" * 24)
    when :ar then "#{AR}junk"
    when :fat32_ar then fat([0xCAFEBABE, 1, 7, 3, FAT_OFFSET, 16, 0].pack('N7'), AR)
    when :fat64_ar then fat([0xCAFEBABF, 1, 7, 3].pack('N4') + [FAT_OFFSET, 16].pack('Q>2') + [0, 0].pack('N2'), AR)
    when :fat_dylib then fat([0xCAFEBABE, 1, 7, 3, FAT_OFFSET, 16, 0].pack('N7'), MACHO64)
    else raise "unknown binary #{kind}"
    end
  end

  def fat(header, slice)
    header.b.ljust(FAT_OFFSET, "\0") + slice + ("\0" * 8)
  end
end
