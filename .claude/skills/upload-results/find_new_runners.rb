# List runners created by an import (same window as competitions/:id/new_runners)
# and propose existing runners they may duplicate.
#
# Usage: bin/rails runner .claude/skills/upload-results/find_new_runners.rb <competition_id>
#
# Prints JSON: { competition: {...}, new_runners: [ { runner: {...}, candidates: [...] } ] }

competition_id = ARGV[0]
abort "usage: find_new_runners.rb <competition_id>" unless competition_id

competition = Competition.find(competition_id)
window      = competition.created_at..(competition.created_at + 10.minutes)

new_runners = Runner.where(created_at: window).includes(:club).order(:id)
new_ids     = new_runners.map(&:id)

MAX_CANDIDATES = 3
MIN_SIMILARITY = 0.55

def norm_dist(a, b)
  max = [ a.length, b.length ].max
  return 1.0 if max.zero?

  Text::Levenshtein.distance(a, b) / max.to_f
end

def similarity(runner, name, surname)
  rn = runner.runner_name.to_s.squish.downcase
  rs = runner.surname.to_s.squish.downcase

  straight = 1 - (norm_dist(rn, name) + norm_dist(rs, surname)) / 2.0
  swapped  = 1 - (norm_dist(rn, surname) + norm_dist(rs, name)) / 2.0

  [ straight, swapped ].max
end

def runner_json(runner)
  {
    id:          runner.id,
    runner_name: runner.runner_name.to_s.squish,
    surname:     runner.surname.to_s.squish,
    padded_name: (runner.runner_name != runner.runner_name.to_s.squish || runner.surname != runner.surname.to_s.squish) || nil,
    yob:         runner.yob,
    gender:      runner.gender,
    club:        runner.club&.club_name,
    wre_id:      runner.wre_id,
    results:     runner.results.count
  }
end

pool = Runner.where.not(id: new_ids + [ RunnerMatching::INVALID_RUNNER_ID ]).includes(:club).to_a

output = new_runners.map do |runner|
  name    = runner.runner_name.to_s.squish.downcase
  surname = runner.surname.to_s.squish.downcase

  # Gender is deliberately ignored: imports from groups without a gender letter
  # (~Open, ~Kids, ...) create runners with gender nil, and the duplicate they
  # should merge into is gendered.
  candidates = pool
    .filter_map do |r|
      sim = similarity(r, name, surname)
      next if sim < MIN_SIMILARITY

      yob_gap = (r.yob.to_i.zero? || runner.yob.to_i.zero?) ? nil : (r.yob - runner.yob).abs
      # Penalise a yob gap beyond ±2 years, but keep the candidate visible.
      score = sim - (yob_gap && yob_gap > 2 ? 0.15 : 0)
      [ score, sim, yob_gap, r ]
    end
    .sort_by { |score, _, _, r| [ -score, r.id ] }
    .first(MAX_CANDIDATES)
    .map { |score, sim, yob_gap, r| runner_json(r).merge(similarity: sim.round(2), score: score.round(2), yob_gap: yob_gap) }

  {
    runner:     runner_json(runner).merge(competition_results: runner.results.joins(:group).where(groups: { competition_id: competition.id }).count),
    candidates: candidates
  }
end

puts JSON.pretty_generate(
  competition: { id: competition.id, name: competition.competition_name, date: competition.date },
  summary:     { new_runners: output.size, with_candidates: output.count { |o| o[:candidates].any? } },
  new_runners: output
)
