# Mark a competition as ECN, set per-group coefficients and compute ECN points.
#
# Usage: bin/rails runner .claude/skills/upload-results/set_ecn.rb <competition_id> <coefficients.json>
#
# coefficients.json: { "<group_name as stored in DB>": <float>, ... }
# Groups missing from the file keep their current coefficient (0 = no points).

competition_id, json_path = ARGV
abort "usage: set_ecn.rb <competition_id> <coefficients.json>" unless competition_id && json_path

competition  = Competition.find(competition_id)
coefficients = JSON.parse(File.read(json_path))

groups   = competition.groups.index_by(&:group_name)
unknown  = coefficients.keys - groups.keys
abort "unknown groups for competition #{competition.id}: #{unknown.inspect}\nexisting: #{groups.keys.sort.inspect}" if unknown.any?

Competition.transaction do
  competition.update!(ecn: true) unless competition.ecn

  coefficients.each do |name, coef|
    groups[name].update!(ecn_coeficient: coef.to_f)
  end

  EcnProcessor.competition_processor(competition)
end

puts "competition #{competition.id} ecn=#{competition.reload.ecn}"
competition.groups.order(:group_name).each do |g|
  scored = g.results.where("ecn_points > 0").count
  puts format("%-8s coef=%-6s results=%-3d with_points=%d", g.group_name, g.ecn_coeficient, g.results.count, scored)
end
