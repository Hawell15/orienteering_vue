# Imports the JSON written by CompetitionJsonExporter: a competition with its
# groups, results and runners exactly as stored in another database (the local
# copy where the upload was checked).
#
# A result is attached to the runner with the exported id when that id still
# names the same person here; otherwise the runner goes through the usual
# Runner.add_runner matching (checksum, then fuzzy) and is created from the
# exported attributes when nothing matches.
class CompetitionJsonParser < BaseParser
  attr_accessor :hash

  def self.matches?(path)
    json = JSON.parse(File.read(path))
    json.is_a?(Hash) && json["format"] == CompetitionJsonExporter::FORMAT
  rescue JSON::ParserError, Errno::ENOENT
    false
  end

  def initialize(path)
    @path          = path
    @hash          = {}
    @return_data   = "competition"
    @return_result = nil
  end

  def convert
    json = JSON.parse(File.read(@path))
    unless json.is_a?(Hash) && json["format"] == CompetitionJsonExporter::FORMAT
      raise ArgumentError, "not a #{CompetitionJsonExporter::FORMAT} file"
    end

    extract_competition_details(json)
    ActiveRecord::Base.transaction { parser(@hash) }
    @return_result
  end

  def extract_competition_details(json)
    competition = json.fetch("competition")

    @hash = {
      competition_name: competition["competition_name"],
      date:             competition["date"].to_date,
      distance_type:    competition["distance_type"],
      location:         competition["location"],
      country:          competition["country"],
      wre_id:           competition["wre_id"],
      ecn:              competition["ecn"] == true,
      groups:           extract_groups_details(json.fetch("groups"))
    }
  end

  def extract_groups_details(json)
    json.map do |group|
      {
        group_name:     Group.normalize_group_name(group.fetch("group_name")),
        ecn_coeficient: group["ecn_coeficient"],
        rang:           group["rang"],
        clasa:          group["clasa"],
        results:        extract_results(group["results"] || [])
      }
    end
  end

  def extract_results(json)
    json.map do |result|
      {
        place:       result["place"],
        time:        result["time"],
        category_id: result["category_id"] || Category::NO_CATEGORY_ID,
        status:      result["status"],
        ecn_points:  result["ecn_points"],
        wre_points:  result["wre_points"],
        membership:  result["club"]
      }.compact.merge(runner_reference(result.fetch("runner")))
    end
  end

  # { runner_id: } when the exported id still names the same person in this
  # database, otherwise { runner: attrs } for Runner.add_runner.
  def runner_reference(json)
    known = Runner.find_by(id: json["id"]) if json["id"]
    return { runner_id: known.id } if known && same_person?(known, json)

    {
      runner: {
        runner_name: json["runner_name"],
        surname:     json["surname"],
        yob:         json["yob"].to_i,
        gender:      json["gender"],
        club:        json["club"],
        wre_id:      json["wre_id"]
      }.compact
    }
  end

  def same_person?(runner, json)
    runner.runner_name.to_s.casecmp?(json["runner_name"].to_s) &&
      runner.surname.to_s.casecmp?(json["surname"].to_s) &&
      (runner.yob.to_i.zero? || json["yob"].to_i.zero? || runner.yob.to_i == json["yob"].to_i)
  end

  # Competition.add_competition only knows the fields of a plain results
  # upload; the ECN flag and the group attributes are applied here.
  def add_competition(hash)
    competition = Competition.add_competition(hash.except(:groups, :ecn))
    competition.update!(ecn: hash[:ecn]) if competition.ecn != hash[:ecn]

    add_groups(hash[:groups], competition)
    @return_result = competition
  end

  def add_groups(hash, competition)
    hash.each do |group_hash|
      group = Group.add_group(group_name: group_hash[:group_name], competition_id: competition.id)
      group.update!(group_hash.slice(:ecn_coeficient, :rang, :clasa).compact)

      add_results(group_hash[:results], group)
    end
  end
end
