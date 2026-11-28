class RelayHtmlParser < HtmlParser
  def initialize(path, relay_type: nil)
    super(path)
    @relay_type = relay_type
  end

  def results_count(group)
    group.competition.distance_type == "Ștafetă clasică" ? 3 : 4
  end

  # Mixed groups ("MW14", "MIX45") carry both genders, so a leg gets no gender
  # and runner matching falls back to name + yob only.
  MIXED_GROUP_PREFIXES = %w[MW MIX].freeze

  def extract_groups_details(json)
    json["groups"]
      .reject { |g| g["name"][/complimentare/i] }
      .map do |group|
        group_name = Group.normalize_group_name(group["name"].split.first)
        {
          group_name: group_name,
          results:    extract_relay_results(json, group, group_gender(group_name))
        }
      end
  end

  def group_gender(group_name)
    return nil if MIXED_GROUP_PREFIXES.any? { |prefix| group_name.start_with?(prefix) }

    extract_gender(group_name.first)
  end

  # SportOrg status 1 is OK. Status 16 shows up on legs the organiser marked
  # but still ranked (the team keeps a place and a time), so it counts too.
  RANKED_STATUSES = [ 1, 16 ].freeze

  def counted_leg?(result)
    RANKED_STATUSES.include?(result["status"].to_i) && result["place"].to_i.positive? && result["result_msec"].to_i.positive?
  end

  # SportOrg encodes relay legs in person bibs as LTTT (L = leg, TTT = team).
  def leg_number(person)
    person["bib"].to_i / 1000
  end

  def extract_relay_results(json, group, gender)
    persons_in_group = json["persons"].select { |p| p["group_id"] == group["id"] }
    person_by_id     = persons_in_group.index_by { |p| p["id"] }
    group_results    = json["results"].select { |r| person_by_id.key?(r["person_id"]) }
    legs_count       = persons_in_group.map { |p| leg_number(p) }.max.to_i

    group_results
      .reject { |r| !counted_leg?(r) }
      .group_by { |r| person_by_id[r["person_id"]]["bib"].to_i % 1000 }
      .filter_map { |team_num, rows| build_team(team_num, rows, person_by_id, json["organizations"], gender, legs_count) }
  end

  def build_team(team_num, rows, person_by_id, organizations, gender, legs_count = nil)
    rows       = rows.sort_by { |r| [ r["order"].to_i, leg_number(person_by_id[r["person_id"]]) ] }
    total_msec = rows.last["result_relay_msec"] || rows.sum { |r| r["result_msec"].to_i }
    clubs      = rows.map { |r| club_name_for(person_by_id[r["person_id"]], organizations) }
                     .reject(&:blank?).uniq

    {
      place:      rows.first["place"].to_i,
      time:       total_msec / 1000,
      team:       clubs.join("/").presence || "Team #{team_num}",
      legs_count: legs_count.to_i.positive? ? legs_count : nil,
      legs:       rows.map { |r| build_leg(person_by_id[r["person_id"]], r, organizations, gender) }
    }
  end

  def distance_type(json)
    return "Ștafetă sprint"  if @relay_type == "sprint"
    return "Ștafetă clasică" if @relay_type == "classic"

    json.dig("data", "relay_leg_count").to_i == 4 ? "Ștafetă sprint" : "Ștafetă clasică"
  end

  def add_results(hash, group)
    return unless hash

    hash.each do |relay_result|
      # A team is complete when it has every leg its group ran; groups of one
      # relay may differ (3-leg elite, 4-leg youth), so prefer the group's own
      # leg count over the competition-wide default.
      next if relay_result[:legs].size != (relay_result[:legs_count] || results_count(group))

      RelayResult.create!(
        place:       relay_result[:place],
        time:        relay_result[:time],
        team:        relay_result[:team],
        category_id: Category::NO_CATEGORY_ID,
        group_id:    group.id,
        legs_count:  relay_result[:legs_count],
        results_id:  relay_result[:legs].map { |leg| add_result(leg, group) }
      )
    end
  end
end
