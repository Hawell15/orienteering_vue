# Mark a Knock-Out Sprint competition as ECN with FIXED points per final place
# (regulation: place 1 = X, 2 = X-20, 3 = X-40, 4 = X-50, 5 = X-60, 6 = X-70,
# eliminated in semis/quarters = 0), where X = coefficient * 100, the coefficient
# already including the National Championship x1.5 when applicable.
#
# Usage: bin/rails runner .claude/skills/upload-results/set_ecn_ko.rb <competition_id> <coefficients.json> [--apply]
# Without --apply it only prints the table (dry run).

competition_id, json_path, flag = ARGV
abort "usage: set_ecn_ko.rb <competition_id> <coefficients.json> [--apply]" unless competition_id && json_path
apply = flag == "--apply"

DEDUCTION = { 1 => 0, 2 => 20, 3 => 40, 4 => 50, 5 => 60, 6 => 70 }.freeze

competition  = Competition.find(competition_id)
coefficients = JSON.parse(File.read(json_path))
groups       = competition.groups.index_by(&:group_name)
unknown      = coefficients.keys - groups.keys
abort "unknown groups: #{unknown.inspect}\nexisting: #{groups.keys.sort.inspect}" if unknown.any?

points_for = lambda do |coef, place|
  return 0.0 if coef.zero? || !DEDUCTION.key?(place)

  (coef * 100 - DEDUCTION[place]).round(2)
end

rows = []
competition.groups.order(:group_name).each do |g|
  coef = coefficients.fetch(g.group_name, 0).to_f
  g.results.includes(membership: :runner).order(:place).each do |r|
    rows << [ g.group_name, coef, r, points_for.(coef, r.place.to_i) ]
  end
end

if apply
  Competition.transaction do
    competition.update!(ecn: true) unless competition.ecn
    coefficients.each { |name, coef| groups[name].update!(ecn_coeficient: coef.to_f) }
    rows.each { |_, _, r, pts| r.update!(ecn_points: pts) }
  end
  puts "APPLIED: competition #{competition.id} ecn=#{competition.reload.ecn}"
else
  puts "DRY RUN (nothing written)"
end

rows.each do |name, coef, r, pts|
  runner = r.membership.runner
  puts format("%-6s coef=%-5s place=%-2d %-6s %s %s", name, coef, r.place, pts, runner.runner_name, runner.surname)
end
