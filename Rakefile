# frozen_string_literal: true

require 'bundler'
Bundler::GemHelper.install_tasks
require 'rspec/core/rake_task'
require 'spree/testing_support/extension_rake'

RSpec::Core::RakeTask.new(:spec)

desc 'Generate the Spree 6.1 dummy app (Postgres DB spree6_spl_test) and migrate it'
task :test_app do
  ENV['LIB_NAME'] = 'spree/spl'
  ENV['DB'] ||= 'postgres'
  ENV['NO_MIGRATE'] = '1'
  Rake::Task['extension:test_app'].invoke

  dummy_path = File.expand_path('spec/dummy', __dir__)
  File.write(File.join(dummy_path, 'config/database.yml'), <<~YAML)
    default: &default
      adapter: postgresql
      encoding: unicode
      min_messages: warning
      pool: <%= ENV.fetch('DB_POOL', 10) %>
      host: <%= ENV.fetch('DB_HOST', nil) %>
      username: <%= ENV.fetch('DB_USERNAME', nil) %>
      password: <%= ENV.fetch('DB_PASSWORD', nil) %>
    development:
      <<: *default
      database: spree6_spl_development
    test:
      <<: *default
      database: spree6_spl_test<%= ENV['TEST_ENV_NUMBER'] %>
  YAML

  bundle_env = { 'BUNDLE_GEMFILE' => File.expand_path('Gemfile', __dir__), 'RAILS_ENV' => 'test' }
  Dir.chdir(dummy_path) do
    system(bundle_env, 'bundle exec rails db:environment:set RAILS_ENV=test > /dev/null 2>&1')
    system(bundle_env, 'bundle exec rake db:drop db:create') || raise('Failed to create spree6_spl_test')
    system(bundle_env, 'bundle exec rails railties:install:migrations') || raise('Failed to install engine migrations')
    # spree:install already created the tags tables; the engine copies would collide.
    Dir.glob('db/migrate/*.acts_as_taggable_on_engine.rb').each { |f| File.delete(f) }
    system(bundle_env, 'bundle exec rails db:migrate') || raise('Failed to migrate spree6_spl_test')
  end
end

task default: :spec
