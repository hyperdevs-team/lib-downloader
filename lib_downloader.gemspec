# frozen_string_literal: true

require_relative 'lib/lib_downloader/version'

Gem::Specification.new do |spec|
  spec.name = 'lib_downloader'
  spec.version = LibDownloader::VERSION
  spec.authors = ['HyperDevs']
  spec.summary = 'Downloads XCFrameworks from Google Artifact Registry and links them with XcodeGen.'
  spec.description = <<~DESC.tr("\n", ' ').strip
    A Rake task that reads a Libfile, downloads the XCFrameworks it lists from a Google Artifact
    Registry generic repository, verifies their checksums and writes an XcodeGen target template
    that links them, embedding dynamic frameworks and copying the resources of static ones.
  DESC
  spec.homepage = 'https://github.com/hyperdevs-team/lib-downloader'
  spec.license = 'Apache-2.0'
  spec.required_ruby_version = '>= 2.7'
  spec.metadata = {
    'source_code_uri' => spec.homepage,
    'changelog_uri' => "#{spec.homepage}/blob/main/CHANGELOG.md",
    'rubygems_mfa_required' => 'true'
  }

  spec.files = Dir['lib/**/*.rb'] + %w[README.md LICENSE CHANGELOG.md]
  spec.require_paths = ['lib']

  spec.add_dependency 'rake', '>= 12'
end
