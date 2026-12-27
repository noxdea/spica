# frozen_string_literal: true

require "spica"
require "zaniah/ui"

module Spica
  # Optional adapter for Zaniah's command palette and combobox matcher API.
  class ZaniahMatcher
    # Matches that remember their labels, which refine does not receive.
    class Results < Array
      attr_reader :labels, :candidates

      def initialize(matches, labels, candidates)
        super(matches)
        @labels, @candidates = labels, candidates
      end
    end
    private_constant :Results

    # @param options [Options] scoring policy; limit and tie_break do not apply
    def initialize(options: DEFAULT_OPTIONS, **settings)
      @options = settings.empty? ? options : Options.new(**options.to_h.merge(settings))
    end

    def match(query, labels)
      search(query, labels, labels.each_index, [])
    end

    # Narrow matches returned by this class to a query that extends theirs.
    def refine(previous, query)
      raise ArgumentError, "previous matches must come from Spica::ZaniahMatcher" unless previous.is_a?(Results)

      search(query, previous.labels, previous.map(&:index), previous.candidates)
    end

    private

    def search(query, labels, indices, candidates)
      matcher = Matcher.for(query, @options)
      if query.empty?
        matches = indices.map { |index| Zaniah::UI::Matcher::Match.new(index: index, score: 0.0, ranges: []) }
        return Results.new(matches, labels, candidates)
      end

      matches = indices.filter_map do |index|
        candidate = candidates[index] ||= Candidate.new(labels[index], index, precompute_mask: false)
        result = matcher.match(candidate)
        next unless result

        label = labels[index]
        unless label.encoding == Encoding::UTF_8 || label.ascii_only?
          raise ArgumentError, "Zaniah labels must be UTF-8 text"
        end

        offsets = [0]
        label.each_char { |char| offsets << offsets.last + char.bytesize }
        ranges = result.positions.map { |position| offsets[position]...offsets[position + 1] }
        Zaniah::UI::Matcher::Match.new(index: index, score: result.score, ranges: ranges)
      end
      matches.sort_by! { |result| [-result.score, labels[result.index].length, result.index] }
      Results.new(matches, labels, candidates)
    end
  end
end
