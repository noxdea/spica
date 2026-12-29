# frozen_string_literal: true

require_relative "test_helper"

# The documented scoring rules, applied to every alignment of short texts.
class RulesTest < Minitest::Test
  ASCII = ["a", "b", "A", "B", "z", "Z", "0", "/", "\\", "-", "_", " ", ".", "@", "[", "`", "{", "\x7f"].freeze
  UNICODE = ["a", "b", "A", "é", "É", "日", "/", "\\", "-", "_", " ", "."].freeze
  WEIGHTS = %i[consecutive boundary slash camel dot basename_bonus leading_gap inner_gap trailing_gap case_bonus].freeze
  SETTINGS = [
    {}, {path_mode: true}, {case_bonus: 0.3}, {case_bonus: -0.2, path_mode: true}, {slash: 0.1, dot: 0.95, camel: 0.99},
    {boundary: 0.05, dot: 0.2, camel: 0.3, slash: 0.4, basename_bonus: 0.5, path_mode: true}, {basename_bonus: -0.5, path_mode: true},
    {leading_gap: -0.3, inner_gap: -0.01, trailing_gap: -0.001}, {leading_gap: -0.001, inner_gap: -0.2, trailing_gap: -0.3}, {consecutive: 0.1},
    {leading_gap: -0.1, inner_gap: 0.02, trailing_gap: -0.1}, {consecutive: 1.2345678, boundary: 0.7654321}, {slash: 3, boundary: 2, consecutive: 1}, {leading_gap: 0.01, inner_gap: 0, trailing_gap: 0.02},
    {consecutive: 0.95, basename_bonus: 0.5, path_mode: true}, {leading_gap: 0, inner_gap: 0, trailing_gap: 0}
  ].freeze

  def text(random, alphabet, range) = Array.new(random.rand(range)) { alphabet.sample(random: random) }.join

  def bonus(options, chars, position)
    before = position.zero? ? "/" : chars[position - 1]
    value = case before
    when "/", "\\" then options.slash
    when "-", "_", " " then options.boundary
    when "." then options.dot
    else before.match?(/\p{Lower}/) && chars[position].match?(/\p{Upper}/) ? options.camel : 0
    end
    folder = chars.rindex { |char| ["/", "\\"].include?(char) }
    value + (options.path_mode && (folder.nil? || position > folder) ? options.basename_bonus : 0)
  end

  def score(options, query, chars, positions)
    return 0.0 if query.empty?
    return Float::INFINITY if query.length == chars.length

    total = positions.first * options.leading_gap + (chars.length - 1 - positions.last) * options.trailing_gap
    positions.each_with_index do |position, index|
      gap = index.zero? ? nil : position - positions[index - 1] - 1
      value = bonus(options, chars, position)
      value = [value, options.consecutive].max if gap == 0
      total += value + (gap || 0) * options.inner_gap + (query[index] == chars[position] ? options.case_bonus : 0)
    end
    total
  end

  def alignments(options, query, chars)
    sensitive = options.case_sensitivity == :sensitive || (options.case_sensitivity == :smart && query.join.match?(/\p{Upper}/))
    same = ->(left, right) { sensitive ? left == right : left.downcase == right.downcase }
    chars.each_index.to_a.combination(query.length).select { |positions| positions.each_with_index.all? { |position, index| same.call(query[index], chars[position]) } }
  end

  def test_scores_are_the_best_of_all_alignments
    random = Random.new(41)
    [ASCII, UNICODE].product(SETTINGS, %i[smart sensitive insensitive]) do |alphabet, setting, case_sensitivity|
      options = Spica::Options.new(case_sensitivity: case_sensitivity, **setting)
      60.times do
        candidate = text(random, alphabet.sample(random.rand(2..alphabet.length), random: random), 0..10)
        chars = candidate.chars
        query = random.rand(6).zero? ? text(random, alphabet, 0..3) : chars.select { random.rand(3).zero? }.join
        query = query.swapcase if random.rand(4).zero?
        best = alignments(options, query.chars, chars).map { |positions| score(options, query.chars, chars, positions) }.max
        name = [query, candidate, setting, case_sensitivity].inspect
        match = Spica.match(query, candidate, options: options)
        next assert_equal([nil, -Float::INFINITY], [match, Spica.score(query, candidate, options: options)], name) unless best

        assert_equal match.score, Spica.score(query, candidate, options: options), name
        next assert_equal(best, match.score, name) if best.infinite?

        assert_in_delta best, match.score, 1e-9, name
        assert_includes alignments(options, query.chars, chars), match.positions, name
        assert_in_delta best, score(options, query.chars, chars, match.positions), 1e-9, name
      end
    end
  end

  def test_long_text_uses_the_first_alignment
    random = Random.new(42)
    [ASCII, UNICODE].product(SETTINGS) do |alphabet, setting|
      options = Spica::Options.new(max_length: 9, **setting)
      40.times do
        candidate = text(random, alphabet, 1..4) + text(random, %w[a b B], 9..12)
        query = text(random, %w[a b], 3..5)
        chars = candidate.chars
        cursor = -1
        positions = query.each_char.map { |char| cursor && (cursor = (cursor + 1...chars.length).find { |index| chars[index].downcase == char }) }
        match = Spica.match(query, candidate, options: options)
        next assert_nil(match) unless positions.all?
        # A run at the strongest position is the best alignment, and is found in any text.
        next if match.positions == (match.positions[0]..match.positions[-1]).to_a

        name = [query, candidate, setting].inspect
        assert_equal positions, match.positions, name
        assert_in_delta greedy_score(options, query.chars, chars, positions), match.score, 1e-9, name
        assert_equal match.score, Spica.score(query, candidate, options: options)
      end
    end
  end

  # Next to the previous character, the first alignment takes the consecutive bonus even when another one is higher.
  def greedy_score(options, query, chars, positions)
    positions.each_with_index.sum do |position, index|
      gap = index.zero? ? nil : position - positions[index - 1] - 1
      (gap == 0 ? options.consecutive : bonus(options, chars, position) + (gap ? gap * options.inner_gap : position * options.leading_gap)) +
        (query[index] == chars[position] ? options.case_bonus : 0)
    end + (chars.length - 1 - positions.last) * options.trailing_gap
  end

  def test_the_limits_count_characters
    text = "xa/a/b/b/c"
    # The best alignment takes the later characters only where the limits allow it.
    exact = Spica.match("abc", text)
    assert_equal exact, Spica.match("abc", text, max_length: 10, max_query: 3)
    greedy = [{max_length: 9}, {max_query: 2}].map { |limits| Spica.match("abc", text, **limits) }
    assert_equal [[1, 5, 9]] * 2, greedy.map(&:positions)
    refute_equal exact.positions, greedy[0].positions
  end

  def test_sessions_rank_every_candidate
    random = Random.new(43)
    SETTINGS.product([ASCII, UNICODE]) do |setting, alphabet|
      letters = alphabet.first(3) + ["/", "_"]
      index = Spica::Index.new(Array.new(80) { text(random, letters, 1..18) }, **setting)
      session = index.session
      20.times do
        query = text(random, letters, 1..5)
        (1..query.length).each do |length|
          session.query = query[0, length]
          expected = index.candidates.filter_map { |candidate| Spica.match(query[0, length], candidate.text, options: index.options)&.then { |match| [candidate, match] } }
            .sort_by { |candidate, match| [-match.score, candidate.length, candidate.index] }
          [2, 7].each { |limit| assert_equal expected.first(limit).map { |candidate, match| [candidate.text, match.score, match.positions, candidate.index] }, session.matches(limit).map(&:to_a), [setting, query, length].inspect }
          assert_equal expected.length, session.total_matches
        end
      end
    end
  end

  def test_the_index_counts_and_orders_its_candidates
    index = Spica::Index.new(%w[b a])
    assert_equal [2, %w[b a], [0, 1], 2], [index.size, index.candidates.map(&:text), index.candidates.map(&:index), index.generation]
    assert_same index, index.add(%w[a c]).remove(%w[b x])
    assert_equal [%w[a c], [1, 2], 4], [index.candidates.map(&:text), index.candidates.map(&:index), index.generation]
    # A text that comes back is registered as a new one.
    assert_equal [1, 2, 3], index.add("b").candidates.map(&:index)
    session = index.session
    assert_equal ["", 3, %w[a c b]], [session.query, session.total_matches, session.matches.map(&:candidate)]
    session.query = +"A"
    assert_equal [0, []], [session.total_matches, session.matches]
    assert_predicate session.query, :frozen?
    first = Spica::Index.new(%w[aa ab ac ad], limit: 3).session
    first.query = "a"
    assert_equal %w[aa ab ac], first.matches.map(&:candidate)
    assert_equal %w[aa ab], first.matches(2).map(&:candidate)
    assert_predicate first.matches(2), :frozen?
    assert_equal %w[aa ab ac ad], first.matches(9).map(&:candidate)
    assert_equal %w[aa ab], Spica.filter("a", %w[aa ab ac ad], limit: 2).map(&:candidate)
  end

  def test_other_encodings
    latin = "abc\xE9/x".dup.force_encoding(Encoding::ISO_8859_1)
    assert_equal ["abcé/x", [3]], Spica.match("é", latin).then { |match| [match.candidate, match.positions] }
    assert_equal [3], Spica.match("\xE9".dup.force_encoding(Encoding::ISO_8859_1), "café/x").positions
    assert_equal "abc", Spica.match("b", "abc".encode(Encoding::US_ASCII)).to_s
    session = Spica::Index.new(["café/x"]).session
    session.query = "\xE9".dup.force_encoding(Encoding::ISO_8859_1)
    assert_equal [1, "é"], [session.total_matches, session.query]
  end

  def test_errors_name_what_is_wrong
    utf16 = "a".encode(Encoding::UTF_16LE)
    undefined = "\x81".dup.force_encoding(Encoding::Windows_1252)
    index = Spica::Index.new
    session = index.session
    broken = "\xFF"
    {
      "invalid case sensitivity" => -> { Spica::Options.new(case_sensitivity: :unknown) }, "invalid tie break" => -> { Spica::Options.new(tie_break: :none) },
      "path_mode must be boolean" => -> { Spica::Options.new(path_mode: nil) }, "terms must be boolean" => -> { Spica::Options.new(terms: nil) },
      "limit must be nonnegative" => -> { Spica::Options.new(limit: 1.5) }, "max_length must be positive" => -> { Spica::Options.new(max_length: 0) }, "max_query must be positive" => -> { Spica::Options.new(max_query: 1.5) }
    }.each { |message, action| assert_equal message, assert_raises(ArgumentError, &action).message }
    WEIGHTS.each { |name| [nil, "1", Float::NAN, Complex(1, 0)].each { |value| assert_equal "#{name} must be finite and real", assert_raises(ArgumentError) { Spica::Options.new(name => value) }.message } }
    assert_equal "limit must be nonnegative", assert_raises(ArgumentError) { session.matches(-1) }.message
    [nil, :a, utf16, broken].each do |bad|
      assert_equal "query must be valid text", assert_raises(ArgumentError) { Spica.match(bad, "a") }.message
      assert_equal "query must be valid text", assert_raises(ArgumentError) { Spica.score(bad, "a", terms: true) }.message
      assert_equal "query must be valid text", assert_raises(ArgumentError) { session.query = bad }.message
      assert_equal "candidate must be valid text", assert_raises(ArgumentError) { Spica.match("a", bad) }.message
    end
    [:a, broken].each { |bad| assert_equal "candidate must be valid text", assert_raises(ArgumentError) { index.remove([bad]) }.message }
    assert_match(/\Aquery encoding: /, assert_raises(ArgumentError) { Spica.match(undefined, "a") }.message)
    assert_match(/\Aquery encoding: /, assert_raises(ArgumentError) { session.query = undefined }.message)
    assert_match(/\Acandidate encoding: /, assert_raises(ArgumentError) { Spica.match("a", undefined) }.message)
    assert_match(/\Acandidate encoding: /, assert_raises(ArgumentError) { index.remove(undefined) }.message)
  end
end
