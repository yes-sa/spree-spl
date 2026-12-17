# frozen_string_literal: true

module Spree
  module Spl
    class Engine < ::Rails::Engine
      engine_name 'spree_spl'

      config.autoload_paths << root.join('app/subscribers').to_s

      # Wiring is done in config/initializers/spree_spl.rb (to_prepare), so it
      # survives code reloading in development.
    end
  end
end
