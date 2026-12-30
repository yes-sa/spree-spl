# frozen_string_literal: true

module Spl
  # Marks an SPL error raised because the customer's club session is gone and could not be renewed.
  # A module, not a class: each service keeps raising its own error, and callers can still tell this
  # case apart with `rescue Spl::SessionExpired`. The message is no use, SPL translates it.
  module SessionExpired
  end
end
