# frozen_string_literal: true

require_relative 'lib/spree/spl/version'

Gem::Specification.new do |spec|
  spec.platform = Gem::Platform::RUBY
  spec.name = 'spree-spl'
  spec.version = Spree::Spl::VERSION
  spec.summary = 'Extension for Spree to allow to integrate with SpartaLoyalty'
  spec.description = 'Extension for Spree to allow to integrate with SpartaLoyalty'
  spec.homepage = 'https://github.com/cloudsailor/spree-spl'
  spec.required_ruby_version = '>= 3.3.0'
  spec.license = 'MIT'

  spec.metadata['homepage_uri'] = spec.homepage
  spec.metadata['source_code_uri'] = "https://github.com/cloudsailor/spree-spl/tree/#{spec.version}"
  spec.metadata['changelog_uri'] = "https://github.com/cloudsailor/spree-spl/releases/tag/#{spec.version}"
  spec.metadata['rubygems_mfa_required'] = 'true'

  spec.authors = ['nika-piotrowska']
  spec.email = ['support@cloudsailor.com']

  spec.files = Dir['CHANGELOG', 'README.md', 'LICENSE', 'docs/**/*', 'lib/**/*', 'app/**/*', 'config/**/*', 'db/**/*']
  spec.require_paths = ['lib']

  # Spree 6.1: headless (Store API + Admin API). The Rails storefront/admin,
  # deface and spree_auth_devise dependencies of the 5.x line are gone.
  spree_version = ['~> 6.1']
  spec.add_dependency 'bigdecimal'
  spec.add_dependency 'phonelib'
  spec.add_dependency 'rails', '>= 7.2', '< 8.3'
  spec.add_dependency 'spree', spree_version
  spec.add_dependency 'spree_api', spree_version
end
