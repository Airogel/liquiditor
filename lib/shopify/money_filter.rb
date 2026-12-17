# frozen_string_literal: true

# Mirrors the production `money` filter in lib/liquid/filters.rb so previews match
# the live site. Production takes the amount in DOLLARS and an optional currency
# symbol; this file previously took CENTS with no currency argument, so the same
# template rendered a 100x-different number here than in production.
module MoneyFilter
  def money(input, currency = "$")
    "#{currency}#{format("%.2f", input.to_f)}"
  end

  # No production equivalent -- kept for Shopify-derived themes only. A theme that
  # uses this will NOT render the same way once deployed.
  def money_with_currency(input, currency = "$", code = "USD")
    "#{currency}#{format("%.2f", input.to_f)} #{code}"
  end
end
