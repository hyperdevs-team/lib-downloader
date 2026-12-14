# frozen_string_literal: true

require 'test_helper'

class ResolverTest < Minitest::Test
  include Fixtures

  def test_downloads_and_embeds_a_dynamic_framework
    publish('Foo', '1.0.0')
    libfile(%w[Foo 1.0.0])
    resolve

    assert Dir.exist?('.libs/Foo.xcframework')
    assert_equal "1.0.0\n", File.read('.libs/.Foo.version')
    assert_equal({ 'Foo' => true }, embedded)
    refute template.key?('postCompileScripts')
    refute File.exist?('.libs/.download-Foo')
  end

  def test_skips_what_is_up_to_date
    publish('Foo', '1.0.0')
    libfile(%w[Foo 1.0.0])
    resolve
    assert_empty resolve.downloads
  end

  def test_downloads_again_when_the_version_changes
    publish('Foo', '1.0.0')
    publish('Foo', '1.1.0')
    libfile(%w[Foo 1.0.0])
    resolve
    libfile(%w[Foo 1.1.0])
    assert_equal %w[Foo-1.1.0.xcframework.zip Foo-1.1.0.xcframework.zip.sha256], resolve.downloads
    assert_equal "1.1.0\n", File.read('.libs/.Foo.version')
  end

  def test_removes_what_is_no_longer_declared
    publish('Foo', '1.0.0')
    libfile(%w[Foo 1.0.0])
    resolve
    libfile
    resolve

    refute Dir.exist?('.libs/Foo.xcframework')
    refute File.exist?('.libs/.Foo.version')
    assert_equal [], template['dependencies']
  end

  def test_fails_on_a_checksum_mismatch
    publish('Foo', '1.0.0', checksum: '0' * 64)
    libfile(%w[Foo 1.0.0])
    error = assert_raises(RuntimeError) { resolve }
    assert_match(/checksum mismatch/, error.message)
    refute File.exist?('.libs/.Foo.version')
  end

  def test_fails_when_the_zip_holds_another_framework
    publish('Foo', '1.0.0', contents: 'Other')
    libfile(%w[Foo 1.0.0])
    error = assert_raises(RuntimeError) { resolve }
    assert_match(/does not contain Foo.xcframework/, error.message)
  end

  def test_tells_static_from_dynamic_binaries
    { 'Thin' => :ar, 'Fat' => :fat32_ar, 'Fat64' => :fat64_ar, 'FatDylib' => :fat_dylib, 'NoBinary' => nil }
      .each { |name, binary| publish(name, '1.0.0', binary: binary) }
    libfile(%w[Thin 1.0.0], %w[Fat 1.0.0], %w[Fat64 1.0.0], %w[FatDylib 1.0.0], %w[NoBinary 1.0.0])
    resolve

    assert_equal({ 'Thin' => false, 'Fat' => false, 'Fat64' => false, 'FatDylib' => true, 'NoBinary' => true },
                 embedded)
  end

  def test_copies_the_resources_of_a_static_framework_named_differently
    publish('libBar', '1.0.0', binary: :ar, framework: 'Bar', bundles: %w[Bar_Bar])
    libfile(%w[libBar 1.0.0])
    resolve

    assert_equal({ 'libBar' => false }, embedded)
    phase = template['postCompileScripts'].first
    assert_equal '$SRCROOT/.libs/copy-static-resources.sh', phase['script']
    script = '.libs/copy-static-resources.sh'
    assert File.executable?(script)
    assert_includes File.read(script), 'for name in libBar; do'
    assert_includes File.read(script), '"$slice"/*.framework/*.bundle'
  end

  def test_the_resources_script_copies_the_bundles_of_the_slice_being_built
    publish('libBar', '1.0.0', binary: :ar, framework: 'Bar', bundles: %w[Bar_Bar])
    libfile(%w[libBar 1.0.0])
    resolve

    destination = File.join(@root, 'App.app')
    env = { 'SRCROOT' => @root, 'TARGET_BUILD_DIR' => @root, 'UNLOCALIZED_RESOURCES_FOLDER_PATH' => 'App.app',
            'PLATFORM_NAME' => 'iphonesimulator' }
    _, status = Open3.capture2e(env, '.libs/copy-static-resources.sh')
    assert status.success?
    assert Dir.exist?(File.join(destination, 'Bar_Bar.bundle'))
  end

  def test_define_tasks_defines_rake_libs
    Rake.application = Rake::Application.new
    LibDownloader.define_tasks
    assert Rake::Task.task_defined?(:libs)
  end
end
