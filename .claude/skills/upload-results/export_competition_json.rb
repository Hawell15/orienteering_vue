# Export the checked LOCAL competition as the database-structured JSON that
# `parser/file_results` imports on production (CompetitionJsonExporter /
# CompetitionJsonParser): competition fields, ECN flag, group coefficients /
# rang / clasa, every result with its category, status and points, and the
# runner each result is attached to (id, wre_id, names, yob, gender, club).
#
# Usage: bin/rails runner .claude/skills/upload-results/export_competition_json.rb <competition_id> <out_file>
#
# Prints JSON: { summary: {...}, groups: [...], new_runners: [...] } — the new
# runners are the ones created by this import (within 10 minutes of the
# competition, like the new-runners page); production does not have them, so
# the parser there will create them from the exported attributes (or match
# them to an existing runner by checksum / fuzzy name).

competition_id, out_file = ARGV
abort "usage: export_competition_json.rb <competition_id> <out_file>" unless competition_id && out_file

competition = Competition.find(competition_id)
path        = CompetitionJsonExporter.new(competition).write(out_file)
data        = JSON.parse(File.read(path))

results     = data["groups"].flat_map { |g| g["results"] }
runner_ids  = results.map { |r| r.dig("runner", "id") }.uniq
window      = (competition.created_at - 10.minutes)..(competition.created_at + 10.minutes)
new_runners = Runner.where(id: runner_ids, created_at: window).order(:id).map do |runner|
  { id: runner.id, runner_name: runner.runner_name, surname: runner.surname, yob: runner.yob,
    gender: runner.gender, club: runner.club&.club_name, results_in_file: results.count { |r| r.dig("runner", "id") == runner.id } }
end

puts JSON.pretty_generate(
  summary: {
    competition_id: competition.id, out_file: path, bytes: File.size(path),
    competition: data["competition"],
    groups: data["groups"].size, results: results.size, runners: runner_ids.size,
    results_with_ecn_points: results.count { |r| r["ecn_points"].to_f.positive? },
    results_with_category:   results.count { |r| r["category_id"] != Category::NO_CATEGORY_ID },
    new_runners: new_runners.size
  },
  groups: data["groups"].map { |g| g.except("results").merge("results" => g["results"].size) },
  new_runners: new_runners
)
