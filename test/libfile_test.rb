# frozen_string_literal: true

require 'test_helper'

class LibfileTest < Minitest::Test
  include Fixtures

  def parse(body)
    File.write('Libfile', body)
    LibDownloader::Libfile.new('Libfile')
  end

  SOURCE = "source project: 'p', location: 'europe', repository: 'r'\n"

  def test_reads_source_and_dependencies
    libfile = parse("#{SOURCE}xcframework 'Foo', '1.2.3'\nxcframework 'Bar-Kit', '2.0.0-beta.1'\n")
    assert_equal({ project: 'p', location: 'europe', repository: 'r' }, libfile.registry)
    assert_equal [%w[Foo 1.2.3], %w[Bar-Kit 2.0.0-beta.1]], libfile.dependencies.map(&:to_a)
  end

  def test_requires_a_source
    error = assert_raises(RuntimeError) { parse("xcframework 'Foo', '1.0.0'\n") }
    assert_match(/`source` is missing project, location, repository/, error.message)
  end

  def test_rejects_an_invalid_name
    assert_raises(RuntimeError) { parse("#{SOURCE}xcframework '../Foo', '1.0.0'\n") }
  end

  def test_rejects_an_invalid_version
    assert_raises(RuntimeError) { parse("#{SOURCE}xcframework 'Foo', '1.0 ; rm'\n") }
  end

  def test_rejects_a_duplicate
    error = assert_raises(RuntimeError) { parse("#{SOURCE}xcframework 'Foo', '1.0.0'\nxcframework 'Foo', '2.0.0'\n") }
    assert_match(/declared twice/, error.message)
  end
end
