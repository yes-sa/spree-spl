# frozen_string_literal: true

# A fake Sparta for request specs: answers /api/tx/sale with a fixed discount
# per basket line and records every request body.
module SpartaStub
  def stub_sparta(discount: 1.0, name: 'UH1. Club discount', coupons: nil, error_code: '0')
    sparta_requests.clear
    stub_request(:post, %r{\Ahttps://spl\.test/}).to_return do |request|
      body = JSON.parse(request.body)
      sparta_requests << [request.uri.path, body]
      response =
        if request.uri.path == '/api/tx/sale'
          sale_response(body, discount: discount, name: name, coupons: coupons, error_code: error_code)
        else
          { errorCode: '0', response: [] }
        end
      { status: 200, body: response.to_json, headers: { 'Content-Type' => 'application/json' } }
    end
  end

  def sparta_requests
    @sparta_requests ||= []
  end

  def sparta_sales
    sparta_requests.filter_map { |path, body| body if path == '/api/tx/sale' }
  end

  private

  def sale_response(body, discount:, name:, coupons:, error_code:)
    basket = body['basket'].map do |item|
      discounts = discount.to_d.positive? ? [{ 'name' => name, 'amount' => discount }] : nil
      item.merge('discountGross' => discount, 'discounts' => discounts)
    end
    response = { 'basket' => basket }
    response['coupons'] = coupons if coupons
    { errorCode: error_code, response: response }
  end
end

RSpec.configure { |config| config.include SpartaStub }
