# frozen_string_literal: true

source 'https://rubygems.org'

# Specify your gem's dependencies in spree-spl.gemspec
gemspec

gem 'rake', '~> 13.0'

group :development, :test do
  gem 'brakeman', require: false
  gem 'pg'
  gem 'propshaft'
  gem 'rubocop', '~> 1.79', '>= 1.79.2', require: false
  gem 'rubocop-rails', '~> 2.33', '>= 2.33.3', require: false
  gem 'rubocop-rails-omakase', require: false
  gem 'spree', '6.1.1'
  gem 'spree_dev_tools', '0.6.3'
end

group :test do
  gem 'rails-controller-testing'
  gem 'webmock'
end
