# Compare runners attached to imported results against the source file.
#
# Usage: bin/rails runner .claude/skills/upload-results/compare_runners.rb <file> <competition_id>
#
# Prints JSON: { competition: {...}, summary: {...}, entries: [...] }.
# Each entry pairs a file result (group + place) with the DB result the parser
# created and reports whether runner_name / surname / yob match exactly after
# the same transliteration Runner.add_runner applies.

file, competition_id = ARGV
abort "usage: compare_runners.rb <file> <competition_id>" unless file && competition_id

competition = Competition.find(competition_id)

parser =
  if file =~ /json$/
    JsonParser.new(file).tap { |p| p.extract_competition_details(JSON.parse(File.read(file))) }
  else
    html = Nokogiri::HTML(File.read(file))
    json = JSON.parse(html.at_css("div#content script").text.sub("\n    var race = ", "").split(";").first)
    HtmlParser.new(file).tap { |p| p.extract_competition_details(json) }
  end

normalize = ->(value) { RussianConversion.convert_from_russian(value.to_s.dup.downcase).titlecase }

entries = []
used_result_ids = []

parser.hash[:groups].each do |group_hash|
  group = Group.find_by(competition_id: competition.id, group_name: group_hash[:group_name])

  group_hash[:results].compact.each do |result_hash|
    file_runner = result_hash[:runner]
    expected = {
      runner_name: normalize.(file_runner[:runner_name]),
      surname:     normalize.(file_runner[:surname]),
      yob:         file_runner[:yob].to_i
    }

    db_result =
      if group
        candidates = Result.where(group_id: group.id, place: result_hash[:place].to_i)
                           .where.not(id: used_result_ids)
                           .includes(membership: [ :runner, :club ]).to_a
        if candidates.size > 1
          # Tie: prefer the result whose runner matches the file entry best, then same time.
          candidates = candidates.sort_by do |r|
            runner = r.membership.runner
            [
              (runner.runner_name == expected[:runner_name] && runner.surname == expected[:surname]) ? 0 : 1,
              r.time == result_hash[:time] ? 0 : 1,
              r.id
            ]
          end
        end
        candidates.first
      end
    used_result_ids << db_result.id if db_result

    runner = db_result&.membership&.runner

    diffs = []
    if runner
      diffs << "runner_name" if runner.runner_name != expected[:runner_name]
      diffs << "surname"     if runner.surname     != expected[:surname]
      diffs << "yob"         if runner.yob.to_i    != expected[:yob]
    end

    entries << {
      group:     group_hash[:group_name],
      place:     result_hash[:place].to_i,
      time:      result_hash[:time],
      file:      {
        raw_name:    file_runner[:runner_name],
        raw_surname: file_runner[:surname],
        club:        file_runner[:club],
        **expected
      },
      db:        runner && {
        result_id:   db_result.id,
        runner_id:   runner.id,
        runner_name: runner.runner_name,
        surname:     runner.surname,
        yob:         runner.yob,
        gender:      runner.gender,
        club:        runner.club&.club_name,
        wre_id:      runner.wre_id,
        results:     runner.results.count
      },
      status:    runner.nil? ? "missing" : (diffs.empty? ? "exact" : "diff"),
      diffs:     diffs
    }
  end
end

summary = entries.group_by { |e| e[:status] }.transform_values(&:count)

puts JSON.pretty_generate(
  competition: { id: competition.id, name: competition.competition_name, date: competition.date },
  summary:     { total: entries.size, exact: summary["exact"].to_i, diff: summary["diff"].to_i, missing: summary["missing"].to_i },
  entries:     entries
)
