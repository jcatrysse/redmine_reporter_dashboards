# frozen_string_literal: true

require_relative 'spec_helper'
require 'yaml'

RSpec.describe 'the locale files' do
  def texts(locale)
    flatten(YAML.load_file(File.expand_path("../config/locales/#{locale}.yml", __dir__))[locale])
  end

  def flatten(tree, prefix = nil)
    tree.each_with_object({}) do |(key, value), all|
      path = [prefix, key].compact.join('.')
      value.is_a?(Hash) ? all.merge!(flatten(value, path)) : all[path] = value.to_s
    end
  end

  # Words that are not the term of Redmine, or not the term the other texts use
  { 'nl' => /\b(je|jouw)\b/i }.each do |locale, words|
    it "uses one word for every term in #{locale}" do
      expect(texts(locale).select { |_, text| text.match?(words) }).to eq({})
    end
  end
end
