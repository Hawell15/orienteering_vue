# Exports a competition as JSON that mirrors the database structure
# (competition → groups → results → runner), the format CompetitionJsonParser
# imports. Used to carry a competition checked on a local copy of the database
# to production with the same fields, coefficients, points and runner
# attachments.
class CompetitionJsonExporter
  FORMAT  = "baza-orientare/competition".freeze
  VERSION = 1

  COMPETITION_ATTRIBUTES = %w[competition_name date location country distance_type wre_id ecn].freeze
  GROUP_ATTRIBUTES       = %w[group_name ecn_coeficient rang clasa].freeze
  RESULT_ATTRIBUTES      = %w[place time category_id status ecn_points wre_points].freeze
  RUNNER_ATTRIBUTES      = %w[id wre_id runner_name surname yob gender].freeze

  attr_reader :competition

  def initialize(competition)
    @competition = competition
  end

  def to_h
    raise ArgumentError, "relay competitions are not supported" if competition.relay?

    {
      "format"      => FORMAT,
      "version"     => VERSION,
      "exported_at" => Time.current.iso8601,
      "competition" => competition.attributes.slice(*COMPETITION_ATTRIBUTES),
      "groups"      => competition.groups.order(:group_name, :id).map { |group| group_hash(group) }
    }
  end

  def to_json(*)
    JSON.pretty_generate(to_h)
  end

  def write(path)
    File.write(path, to_json)
    path
  end

  private

  def group_hash(group)
    results = group.results
                   .where(parent_result_id: nil)
                   .includes(membership: [ :club, { runner: :club } ])
                   .order(:place, :id)

    group.attributes.slice(*GROUP_ATTRIBUTES).merge("results" => results.map { |result| result_hash(result) })
  end

  def result_hash(result)
    result.attributes.slice(*RESULT_ATTRIBUTES).merge(
      "club"   => result.membership.club&.club_name,
      "runner" => runner_hash(result.membership.runner)
    )
  end

  def runner_hash(runner)
    runner.attributes.slice(*RUNNER_ATTRIBUTES).merge("club" => runner.club&.club_name)
  end
end
