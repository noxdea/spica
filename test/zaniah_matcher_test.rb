# frozen_string_literal: true

require_relative "test_helper"
require "spica/zaniah_matcher"

class ZaniahMatcherTest < Minitest::Test
  def test_matches_keep_input_indices_including_duplicate_labels
    labels = ["save", "open", "save"]
    matches = Spica::ZaniahMatcher.new.match("sa", labels)

    assert_equal [0, 2], matches.map(&:index)
    assert_equal [[0...1, 1...2], [0...1, 1...2]], matches.map(&:ranges)
    assert matches.all? { |match| match.is_a?(Zaniah::UI::Matcher::Match) }
  end

  def test_unicode_character_positions_become_utf8_byte_ranges
    labels = ["日本/🙂/e\u0301.rb", "other"]
    matches = Spica::ZaniahMatcher.new.match("日🙂e", labels)

    assert_equal [0], matches.map(&:index)
    assert_equal [0...3, 7...11, 12...13], matches.first.ranges
    highlighted = Zaniah::UI::Matcher.segments(labels.first, matches.first.ranges).select(&:last).map(&:first)
    assert_equal ["日", "🙂", "e\u0301"], highlighted
    assert_equal [0, 1], Spica::ZaniahMatcher.new.match("", labels).map(&:index)
    assert_equal [[], []], Spica::ZaniahMatcher.new.match("", labels).map(&:ranges)
  end

  def test_refined_queries_equal_fresh_matches
    labels = ["Open File", "open folder", "Save", "日本 open", "Save", "Reopen", "Close"]
    session = Zaniah::UI::Matcher::Session.new(labels, Spica::ZaniahMatcher.new)
    ["", "o", "op", "ope", "opeF", "opeFi", "s", "sa"].each do |query|
      assert_equal Spica::ZaniahMatcher.new.match(query, labels), session.results(query), query
    end
    assert_raises(ArgumentError) { Spica::ZaniahMatcher.new.refine([], "a") }
  end

  def test_options_apply_to_labels
    labels = ["Open File", "File: Open", "Save"]
    session = Zaniah::UI::Matcher::Session.new(labels, Spica::ZaniahMatcher.new(terms: true))
    assert_equal [0, 1], session.results("open fi").map(&:index).sort
    assert_equal [0...3, 6...7], session.results("open fil").find { |match| match.index == 1 }.ranges.then { |ranges| [ranges[0].begin...ranges[2].end, ranges[3]] }
    assert_equal [0], Spica::ZaniahMatcher.new.match("open fi", labels).map(&:index)
  end

  def test_results_are_ordered_by_score_length_and_index
    labels = ["xx open", "open file", "open", "reopen", "openings", "opencast", "other"]
    matches = Spica::ZaniahMatcher.new.match("open", labels)
    assert_equal [2, 4, 5, 1, 0, 3], matches.map(&:index)
    assert_equal matches.map { |match| Spica.score("open", labels[match.index]) }, matches.map(&:score)
    assert_equal [0.0], Spica::ZaniahMatcher.new.match("", ["a"]).map(&:score)
    assert_equal [0], Spica::ZaniahMatcher.new(options: Spica::Options.new(case_sensitivity: :sensitive)).match("o", ["o", "O"]).map(&:index)
  end

  def test_non_utf8_multibyte_labels_fail_before_returning_wrong_ranges
    assert_raises(ArgumentError) { Spica::ZaniahMatcher.new.match("é", ["é".encode(Encoding::ISO_8859_1)]) }
  end
end
