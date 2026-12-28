# Be sure to restart your server when you modify this file.

# Configure parameters to be partially matched (e.g. passw matches password) and filtered from the log file.
# Use this to limit dissemination of sensitive information.
# See the ActiveSupport::ParameterFilter documentation for supported notations and behaviors.
Rails.application.config.filter_parameters += [
  :passw, :email, :secret, :token, :_key, :crypt, :salt, :certificate, :otp, :ssn, :cvv, :cvc
]

# LLM-01 (ADR-DEV-025 A9): the content of a proposal stays out of the request log. The match is exact, so no other
# parameter is affected.
Rails.application.config.filter_parameters += [/\Ainput\z/, /\A(doc_no|lot_no|product_code|source_party_name)\z/]

# ONT-06: the text of an ontology query can hold document numbers and party names.
Rails.application.config.filter_parameters += [/\Aquery\z/]
