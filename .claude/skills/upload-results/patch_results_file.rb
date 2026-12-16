# Write a copy of the results file in which every person's name / birth year is
# replaced by the values of the runner the result ended up attached to in the
# LOCAL database (after the Step 5 corrections and the Step 6 merges).
#
# Uploading that copy on production makes the parser's transliteration +
# fuzzy matching land on the same runners, so the manual prod import needs no
# renaming afterwards.
#
# Usage: bin/rails runner .claude/skills/upload-results/patch_results_file.rb <file> <competition_id> <out_file>
#
# Supports SportOrg HTML (`var race = {...};`) and the JSON format of JsonParser.
# Only the embedded data is rewritten (the parser reads nothing else); the
# visible HTML tables keep the original names.
# Prints JSON: { summary: {...}, changes: [...], warnings: [...] }.

file, competition_id, out_file = ARGV
abort "usage: patch_results_file.rb <file> <competition_id> <out_file>" unless file && competition_id && out_file

competition = Competition.find(competition_id)
normalize   = ->(value) { RussianConversion.convert_from_russian(value.to_s.dup.downcase).titlecase }

changes  = []
warnings = []
used_ids = []

# Finds the DB result the parser created for a file entry (group + place), preferring
# an exact name match on ties (same approach as compare_runners.rb).
find_db_result = lambda do |group_name, place, expected|
  group = Group.find_by(competition_id: competition.id, group_name: group_name)
  next nil unless group

  candidates = Result.where(group_id: group.id, place: place.to_i).where.not(id: used_ids)
                     .includes(membership: :runner).to_a
  candidates = candidates.sort_by do |r|
    runner = r.membership.runner
    [ (runner.runner_name == expected[:runner_name] && runner.surname == expected[:surname]) ? 0 : 1, r.id ]
  end
  candidates.first.tap { |r| used_ids << r.id if r }
end

# Returns the DB runner when its stored name / yob differ from what the file would produce.
patch_for = lambda do |group_name, place, raw_family, raw_given, raw_yob|
  expected = { runner_name: normalize.(raw_family), surname: normalize.(raw_given), yob: raw_yob.to_i }
  db_result = find_db_result.(group_name, place, expected)
  unless db_result
    warnings << "no DB result for #{group_name} place #{place} (#{raw_family} #{raw_given})"
    next nil
  end

  runner = db_result.membership.runner
  diffs  = []
  diffs << "runner_name" if runner.runner_name != expected[:runner_name]
  diffs << "surname"     if runner.surname     != expected[:surname]
  diffs << "yob"         if runner.yob.to_i.positive? && runner.yob.to_i != expected[:yob]
  next nil if diffs.empty?

  # The patched (Latin) value must survive the parser's own normalisation unchanged.
  %i[runner_name surname].each do |attr|
    stored = runner.public_send(attr)
    warnings << "#{group_name} p#{place}: stored #{attr} '#{stored}' is not stable under titlecase ('#{normalize.(stored)}'); prod may still differ" if normalize.(stored) != stored
  end

  changes << {
    group: group_name, place: place.to_i, result_id: db_result.id, runner_id: runner.id, diffs: diffs,
    from: { family: raw_family, given: raw_given, yob: raw_yob.to_i, transliterated: "#{expected[:runner_name]} #{expected[:surname]}" },
    to:   { family: runner.runner_name, given: runner.surname, yob: runner.yob }
  }
  runner
end

content = File.read(file)

if file =~ /json$/i
  data = JSON.parse(content)
  data["groups"].each do |group|
    group_name = Group.normalize_group_name(group["name"])
    group["results"].each do |result|
      next if result.blank?

      family, given = result["runner_name"].to_s.split(" ", 2)
      yob = result["date_of_birth"] == "Null" ? 0 : result["date_of_birth"].to_date.year
      runner = patch_for.(group_name, result["place"], family, given, yob)
      next unless runner

      result["runner_name"]   = "#{runner.runner_name} #{runner.surname}"
      result["date_of_birth"] = "#{runner.yob}-01-01" if runner.yob.to_i.positive?
    end
  end
  File.write(out_file, JSON.pretty_generate(data))
else
  prefix   = "\n    var race = "
  start    = content.index(prefix) or abort "no `var race` block found in #{file}"
  json_beg = start + prefix.length
  json_end = content.index(";", json_beg) or abort "no `;` after the race JSON"
  original = content[json_beg...json_end]
  data     = JSON.parse(original)

  by_person = data["results"].group_by { |r| r["person_id"] }
  data["groups"].each do |group|
    group_name = Group.normalize_group_name(group["name"])
    data["persons"].select { |p| p["group_id"] == group["id"] }.each do |person|
      result = by_person[person["id"]]&.first
      next unless result && result["place"].to_i.positive?

      yob    = person["birth_date"] ? person["birth_date"].to_date.year : 0
      runner = patch_for.(group_name, result["place"], person["surname"], person["name"], yob)
      next unless runner

      person["surname"]    = runner.runner_name
      person["name"]       = runner.surname
      person["birth_date"] = "#{runner.yob}-01-01" if runner.yob.to_i.positive?
    end
  end

  patched = JSON.generate(data)
  abort "patched JSON contains ';' which the parser splits on" if patched.include?(";")
  File.write(out_file, content[0...json_beg] + patched + content[json_end..])
end

puts JSON.pretty_generate(
  summary:  { competition_id: competition.id, file: file, out_file: out_file, changed: changes.size, warnings: warnings.size },
  changes:  changes,
  warnings: warnings
)
