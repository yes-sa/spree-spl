# frozen_string_literal: true

module Spree
  module Api
    module V3
      module Store
        module SplLoyalty
          # Club account of the signed-in customer. Replaces the Spree 5
          # storefront `account/profile` actions (login_code, registration_code,
          # connect_loyalty_account, register_loyalty_account, the `user[spl]`
          # part of `update`) and the API v3 customer decorator. Same services,
          # same Sparta calls; Turbo re-renders became JSON:
          #
          # * success                    -> 200 with the loyalty state
          # * "enter the SMS code" steps -> 202 `{ next_step:, message:, phone_e164: }`
          # * Sparta / validation errors -> 422 `{ error: { code:, message: } }`
          class CustomersController < Store::BaseController
            include ::BooleanHelper
            include ::ErrorHandlingHelper

            prepend_before_action :require_authentication!
            before_action :validate_login_code_request, only: %i[login_code registration_code]

            # GET /api/v3/store/customer/loyalty(?expand=me)
            def show
              render json: loyalty_state
            end

            # PATCH /api/v3/store/customer/loyalty  { spl: { card_number, card_active, accept_terms? } }
            #
            # Spree 5 profile#update: the cart takes the submitted card, an
            # activated card is validated in Sparta, then the card fields are
            # stored on the customer whatever the validation said (the error
            # was a flash message). Kept as is; the error comes back as 422.
            def update
              spl = spl_card_params
              return render json: loyalty_state if spl.nil?

              validation_error = validate_spl_no_card(spl)
              sync_spl_metafields(spl)

              if validation_error
                render_error(code: 'spl_card_invalid', message: validation_error, status: :unprocessable_content,
                             details: loyalty_state)
              else
                render json: loyalty_state
              end
            end

            # GET /api/v3/store/customer/loyalty/coupons
            def coupons
              list, session_expired = ::Spl::CustomerData.coupons_safely(current_user, current_store)
              render json: { data: Array(list), session_expired: session_expired }
            end

            # PATCH /api/v3/store/customer/login_code  { user: { phone, accept_spl_terms } }
            def login_code
              ::Spl::SendOtpService.new(DateTime.current, phone_parser.country_code, phone_parser.national_number,
                                        current_store).call
              update_user_after_otp_request
              render json: { next_step: 'connect_loyalty_account', phone_e164: phone_parser.e164 }
            rescue ::Spl::SendOtpService::SplSendOtpError => e
              render_spl_error(e)
            end

            # PATCH /api/v3/store/customer/registration_code  { user: { phone, accept_spl_terms, email? } }
            def registration_code
              otp_params = user_params_hash.merge(mobile_country: phone_parser.country_code,
                                                  phone_number: phone_parser.national_number)
              ::Spl::RequestOtpService.new(DateTime.current, current_store, otp_params).call
              update_user_after_otp_request
              render json: { next_step: 'register_loyalty_account', phone_e164: phone_parser.e164 }
            rescue ::Spl::RequestOtpService::SplRequestOtpError, ::Spl::OauthTokenService::OauthTokenError => e
              render_spl_error(e)
            end

            # POST /api/v3/store/customer/connect_loyalty_account  { user: { spl_auth_code, card_number? } }
            def connect_loyalty_account
              assign_card_number
              ::Spl::CustomerData.clear_cache(current_user)
              render json: loyalty_state
            rescue ::Spl::LoginAccountService::SplLoginAccountError,
                   ::AssignSpartaCardNumberService::AssignSpartaCardNumberError,
                   ::Spl::MeService::SplMeError => e
              render_spl_error(e)
            end

            # POST /api/v3/store/customer/register_loyalty_account  { user: { spl_auth_code } }
            def register_loyalty_account
              user = current_user
              ::Spl::RegisterAccountService.new(user, current_store, params.dig('user', 'spl_auth_code')).call
              user.reload
              ::Spl::CustomerData.clear_cache(user)

              return render json: loyalty_state if ::Spl::CustomerData.connected?(user)

              # Registered, but the session upgrade failed: send a login code
              # so the customer can finish with connect_loyalty_account.
              phone = ::PhoneParserService.new(user.phone)
              ::Spl::SendOtpService.new(DateTime.current, phone.country_code, phone.national_number, current_store).call
              render_next_step(I18n.t('spl.user.registration_success_enter_login_code'), phone)
            rescue ::Spl::RegisterAccountService::SplRegisterAccountError => e
              handle_register_error(e)
            rescue ::Spl::OauthTokenService::OauthTokenError => e
              render_spl_error(e)
            end

            private

            def loyalty_state
              expand = params[:expand].to_s.split(',').map(&:strip)
              ::Spl::Api::LoyaltyState.customer(current_user.reload, store: current_store, expand: expand)
            end

            # PERSON_MOBILE_ALREADY_EXISTS / PERSON_EMAIL_ALREADY_EXISTS: log in
            # with the code the customer typed and attach the existing card;
            # when that code is spent, send a fresh SMS (Spree 5 behaviour).
            def handle_register_error(error) # rubocop:disable Metrics/MethodLength
              user = current_user
              parsed = ::Spl::ErrorPayloadParser.parse(error.message) || {}
              error_code = parsed.is_a?(Hash) ? parsed['errorCode'] : nil
              return render_spl_error(error) unless %w[PERSON_MOBILE_ALREADY_EXISTS PERSON_EMAIL_ALREADY_EXISTS].include?(error_code)

              begin
                ::Spl::LoginAccountService.new(user, current_store, params).call
                ::AssignSpartaCardNumberService.new(user, current_store).call
                user.reload
                ::Spl::CustomerData.clear_cache(user)
                render json: loyalty_state
              rescue StandardError => connect_error
                Rails.logger.error("[SPL] Auto-connect after PERSON_EXISTS failed: #{connect_error.class}: #{connect_error.message}")
                phone = ::PhoneParserService.new(user.phone)
                begin
                  ::Spl::SendOtpService.new(DateTime.current, phone.country_code, phone.national_number, current_store).call
                  key = error_code == 'PERSON_MOBILE_ALREADY_EXISTS' ? 'person_mobile_already_exists_sms' : 'person_email_already_exists_sms'
                  render_next_step(I18n.t("spl.errors.#{key}", email: user.email), phone)
                rescue ::Spl::SendOtpService::SplSendOtpError => otp_error
                  render_spl_error(otp_error)
                end
              end
            end

            def render_next_step(message, phone)
              render json: { next_step: 'connect_loyalty_account', message: message, phone_e164: phone.e164 },
                     status: :accepted
            end

            def render_spl_error(error)
              clear_errors(current_user)
              handle_spl_error(error, current_user)
              message = current_user.errors.full_messages.first.presence || error.message
              render_error(code: 'spl_error', message: message, status: :unprocessable_content)
            end

            def assign_card_number
              ::Spl::LoginAccountService.new(current_user, current_store, params).call
              ::AssignSpartaCardNumberService.new(current_user, current_store).call
            end

            def validate_login_code_request
              errors = []
              errors << I18n.t('spl.user.errors.must_accept_yc_terms') unless cast_boolean(user_params_hash[:accept_spl_terms])
              errors << "#{Spree.customer_class.human_attribute_name(:phone)} #{I18n.t('spl.user.errors.invalid_phone')}" unless phone_parser.valid?
              return if errors.empty?

              render_error(code: 'spl_validation_error', message: errors.join(', '), status: :unprocessable_content,
                           details: { errors: errors })
            end

            def update_user_after_otp_request
              current_user.update(phone: user_params_hash[:phone])
              ::Spl::Metafields.set_accept_terms(current_user, true)
            end

            def phone_parser
              @phone_parser ||= ::PhoneParserService.new(user_params_hash[:phone])
            end

            def user_params_hash
              source = params[:user].presence || params
              source.permit(:phone, :accept_spl_terms, :email).to_h.with_indifferent_access
            end

            def spl_card_params
              params[:spl] || params.dig(:user, :spl)
            end

            # Spree 5 profile#validate_spl_no_card.
            # @return [String, nil] the validation error message
            def validate_spl_no_card(spl)
              return unless spl[:card_number]

              update_carts(spl[:card_number], spl[:card_active])
              return unless cast_boolean(spl[:card_active])

              ::Spl::ValidateCardService.new(spl[:card_number], current_user, current_store).call
              nil
            rescue ::Spl::ValidateCardService::SplCardValidationError => e
              e.message
            end

            # Spree 5 put the card on the customer's last order while it was
            # still in checkout; in Spree 6 that is the customer's newest open cart.
            def update_carts(card_number, active)
              cart = current_user.carts.order(:created_at).last
              return if cart.nil?

              ::Spl::Metafields.set_card_number(cart, card_number)
              ::Spl::Metafields.set_card_active(cart, active.nil? ? nil : cast_boolean(active))
            end

            def sync_spl_metafields(spl)
              ::Spl::Metafields.set_card_number(current_user, spl[:card_number])
              ::Spl::Metafields.set_card_active(current_user, spl[:card_active].nil? ? nil : cast_boolean(spl[:card_active]))
              # Spree 5 profile update wiped the consent (the form never sent it);
              # the API v3 decorator stored it when sent. Both kept.
              ::Spl::Metafields.set_accept_terms(current_user,
                                                 spl.key?(:accept_terms) ? cast_boolean(spl[:accept_terms]) : nil)
            end
          end
        end
      end
    end
  end
end
