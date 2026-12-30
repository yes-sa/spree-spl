# frozen_string_literal: true

module Spl
  # Writes SPL data to the customer's private metadata on top of what is in the database now, so
  # that two requests of one customer do not undo each other's tokens.
  module CustomerMetadata
    module_function

    def merge!(user, attributes)
      synchronize(user) { |current| write(user, current, attributes) }
    end

    # The row is locked through a query of its own: `user.with_lock` refuses a record with unsaved
    # changes, and the current user may well have some.
    def synchronize(user)
      user.class.transaction do
        yield user.class.unscoped.lock.find(user.id).private_metadata || {}
      end
    end

    # No validations or callbacks: an old account with incomplete data must still get its tokens.
    def write(user, current, attributes = {})
      user.update_columns(private_metadata: current.merge(attributes)) # rubocop:disable Rails/SkipsModelValidations
    end
  end
end
