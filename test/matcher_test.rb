# frozen_string_literal: true

require_relative "test_helper"

class MatcherTest < Minitest::Test
  def test_fzy_public_ranking_cases
    # Ranking assertions from jhawthorn/fzy test/test_match.c (MIT), accessed
    # 2026-09-09. The numerical score is deliberately not part of compatibility.
    cases = [
      ["amor", "app/models/order", "app/models/zrder"],
      ["amo", "app/models/foo", "app/m/foo"],
      ["gemfil", "Gemfile", "Gemfile.lock"],
      ["abce", "abcdef", "abc de"],
      ["abc", "    a b c ", " a  b  c "],
      ["abc", " a b c    ", " a  b  c "],
      ["test", "tests", "testing"],
      ["test", "testing", "/testing"]
    ]
    cases.each { |query, better, worse| assert_operator Spica.score(query, better), :>, Spica.score(query, worse), [query, better, worse].inspect }
    assert_equal [0, 4, 5], Spica.match("amo", "app/models/foo").positions
    assert_equal [0, 4, 11, 12], Spica.match("amor", "app/models/order").positions
    assert_equal [2, 4, 6], Spica.match("abc", "a/a/b/c/c").positions
  end

  def test_case_unicode_and_long_inputs
    assert_nil Spica.match("FO", "foo")
    assert Spica.match("FO", "foo", case_sensitivity: :insensitive)
    match = Spica.match("日🙂e", "日本/🙂/e\u0301.rb")
    assert_equal [0, 3, 5], match.positions
    assert Spica.match("aa", "a" * 4096)
    assert_nil Spica.match("aaaa", "aa")
    assert_equal [], Spica.match("", "foo").positions
    assert_equal(-Float::INFINITY, Spica.score("z", "foo"))
  end

  def test_positions_property
    random = Random.new(12)
    alphabet = %w[a b C D / _ 日 🙂]
    2_000.times do
      candidate = Array.new(random.rand(1..40)) { alphabet.sample(random: random) }.join
      query = candidate.chars.select { random.rand(4).zero? }.join
      match = Spica.match(query, candidate)
      assert match
      assert_equal query, match.positions.map { |p| candidate[p] }.join
      assert_equal match.positions.sort.uniq, match.positions
    end
  end

  def test_sessions_equal_full_search_with_backspace_and_mutations
    paths = ["foo.rb", "FOO.rb", "food.txt", "src/core.rb", "src/codec.rb", "日本語", "frob"]
    index = Spica::Index.new(paths)
    session = index.session
    ["", "f", "fo", "foo", "fo", "fO", "src", "sc", "日本", "", "fo"].each do |query|
      session.query = query
      assert_equal Spica.filter(query, paths).map(&:candidate), session.matches.map(&:candidate)
    end
    index.add("forum.rb")
    paths << "forum.rb"
    assert_equal Spica.filter("fo", paths).map(&:candidate), session.matches.map(&:candidate)
    index.remove("foo.rb")
    refute_includes session.matches.map(&:candidate), "foo.rb"
    assert_equal [], session.matches(0)
  end

  def test_terms_match_in_any_order
    paths = ["app/models/user.rb", "app/models/order.rb", "user/model test.rb", "README.md"]
    matches = Spica.filter("user  model", paths, terms: true)
    assert_equal ["app/models/user.rb", "user/model test.rb"], matches.map(&:candidate)
    assert_equal [4, 5, 6, 7, 8, 11, 12, 13, 14], matches.first.positions
    assert_equal matches.map(&:candidate), Spica.filter("model\u3000user ", paths, terms: true).map(&:candidate)
    assert_empty Spica.filter("user  model", paths)

    assert_in_delta Spica.score("user", paths[0]) + Spica.score("mod", paths[0]), Spica.score("user mod", paths[0], terms: true)
    assert_equal Spica.match("user", paths[0]), Spica.match(" user ", paths[0], terms: true)
    assert_equal [], Spica.match(" ", paths[0], terms: true).positions
    assert_equal(-Float::INFINITY, Spica.score("user xyz", paths[0], terms: true))
    # Each term decides about case for itself.
    assert_equal ["README.md"], Spica.filter("READ MD", paths, terms: true, case_sensitivity: :insensitive).map(&:candidate)
    assert_empty Spica.filter("READ MD", paths, terms: true)
    assert_equal ["README.md"], Spica.filter("READ md", paths, terms: true).map(&:candidate)
    assert_raises(ArgumentError) { Spica::Options.new(terms: 1) }
    assert_raises(ArgumentError) { Spica.match("\xFF", "a", terms: true) }
  end

  def test_random_term_sessions_equal_fresh_filters
    random = Random.new(9)
    alphabet = ["a", "b", "C", "/", " ", "日"]
    text = ->(range) { Array.new(random.rand(range)) { alphabet.sample(random:) }.join }
    index = Spica::Index.new(Array.new(200) { text.call(1..14) }, terms: true)
    session, query = index.session, ""
    800.times do
      query = random.rand(4).zero? ? query[0...-1] : query + alphabet.sample(random:)
      query = text.call(0..4) if random.rand(8).zero?
      session.query = query
      expected = index.candidates.filter_map { |candidate| Spica.match(query, candidate.text, terms: true)&.then { |match| [candidate, match] } }
        .sort_by { |candidate, match| [-match.score, candidate.length, candidate.index] }
      assert_equal expected.length, session.total_matches, query.inspect
      assert_equal expected.first(20).map { |candidate, match| [candidate.text, match.positions] },
        session.matches(20).map { |match| [match.candidate, match.positions] }, query.inspect
    end
  end

  def test_random_sessions_equal_ranking_every_candidate
    random = Random.new(7)
    alphabets = [%w[a b c / _ .], %w[a b A B / -], ["a", "é", "É", "日", "İ", "/", "\u212A", "k"]]
    settings = [{}, {tie_break: :index}, {path_mode: true}, {case_bonus: 0.3}, {case_bonus: -0.2}, {consecutive: 0.5},
      {consecutive: 1.2345678}, {inner_gap: -0.001}, {case_sensitivity: :insensitive}, {max_length: 8}]
    text = ->(alphabet, range) { Array.new(random.rand(range)) { alphabet.sample(random:) }.join }
    settings.product(alphabets) do |options, alphabet|
      index = Spica::Index.new(Array.new(60) { text.call(alphabet, 1..24) }, **options)
      session = index.session
      query = ""
      30.times do |step|
        index.add(text.call(alphabet, 1..24)) if step % 10 == 9
        query = random.rand(4).zero? ? query[0...-1] : query + alphabet.sample(random:)
        query = text.call(alphabet, 0..4) if random.rand(8).zero?
        matcher = Spica::Matcher.new(query, index.options)
        expected = index.candidates.filter_map { |candidate| (match = matcher.match(candidate)) && [candidate, match] }
        expected.sort_by! { |candidate, match| [-match.score, options[:tie_break] ? 0 : candidate.length, candidate.index] }
        session.query = query
        [1, 5, 100].each do |limit|
          assert_equal expected.first(limit).map(&:last), session.matches(limit), [options, query, limit].inspect
        end
        assert_equal expected.length, session.total_matches
      end
    end
  end

  def test_limit_never_discards_candidates_needed_by_next_query
    session = Spica::Index.new(%w[ab ac ad ae]).session
    session.query = "a"
    assert_equal ["ab"], session.matches(1).map(&:candidate)
    session.query = "ae"
    assert_equal ["ae"], session.matches(1).map(&:candidate)
  end

  def test_deterministic_registration_order_and_options
    20.times do |seed|
      input = %w[ab ac ad].shuffle(random: Random.new(seed))
      assert_equal input, Spica.filter("a", input).map(&:candidate)
    end
    assert_raises(ArgumentError) { Spica::Options.new(limit: -1) }
    assert_raises(ArgumentError) { Spica::Options.new(case_sensitivity: :unknown) }
  end

  def test_matches_equal_full_sort_for_random_limits_and_tie_rules
    random = Random.new(33)
    paths = Array.new(400) { |index| "#{%w[a A b B _ /].sample(random:)}#{index}/#{%w[alpha beta gamma].sample(random:)}" }
    [:shorter, :index].each do |tie_break|
      index = Spica::Index.new(paths, tie_break:)
      session = index.session
      100.times do
        query = %w[a ab ba b B ga _ z].sample(random:)
        session.query = query
        full = paths.each_with_index.filter_map do |path, registration|
          match = Spica.match(query, path)
          [match, registration] if match
        end
        full.sort_by! { |match, registration| [-match.score, *(tie_break == :shorter ? [match.candidate.length] : []), registration] }
        limit = random.rand(0..450)
        assert_equal full.first(limit).map { |match, _| match.candidate }, session.matches(limit).map(&:candidate)
        assert_equal full.length, session.total_matches
      end
    end
  end

  def test_unicode_case_folding_configuration_and_mutability
    paths = ["éclair", "日本/モデル.rb", "İstanbul", "Straße", "e\u0301x", "🙂.rb"]
    index = Spica::Index.new(paths)
    index.add("éclair".encode(Encoding::ISO_8859_1))
    assert_equal paths.length, index.size
    index.remove("éclair".encode(Encoding::ISO_8859_1))
    assert_equal paths.length - 1, index.size
    assert_equal [0], Spica.match("İ", "İstanbul").positions
    assert_nil Spica.match("ss", "Straße", case_sensitivity: :insensitive)
    refute_equal Spica.score("ab", "a_b"), Spica.score("ab", "a_b", boundary: 0.1)
    assert_equal 1, Spica.filter("a", %w[ab ac ad], options: Spica::Options.new(limit: 1)).length
    source = +"abc"
    index = Spica::Index.new([source])
    source.replace("zzz")
    session = index.session
    session.query = "a"
    result = session.matches
    assert_equal "abc", result.first.candidate
    assert_same result, session.matches
    assert_raises(FrozenError) { result.clear }
    assert_raises(FrozenError) { result.first.positions.clear }
    [Float::INFINITY, Float::NAN, "1", Complex(1, 2)].each { |number| assert_raises(ArgumentError) { Spica::Options.new(slash: number) } }
    [nil, 42, "\xff".b].each { |bad| assert_raises(ArgumentError) { Spica.match(bad, "abc") } }
    assert_raises(ArgumentError) { Spica::Options.new(max_length: 0) }
    assert_raises(ArgumentError) { Spica::Options.new(path_mode: :yes) }
  end
end
