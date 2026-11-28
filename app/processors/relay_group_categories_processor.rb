class RelayGroupCategoriesProcessor < GroupCategoriesProcessor
  # The group rang is built from the runners of the best teams: 12 runners in
  # total, i.e. the best 4 teams of a 3-leg group or the best 3 teams of a
  # 4-leg group. The leg count is read from the group's own teams; the
  # competition type is only a fallback for groups without teams.
  RANG_RUNNERS   = 12
  RANG_TOP_TEAMS = {
    "Ștafetă sprint"  => 3,
    "Ștafetă clasică" => 4
  }.freeze

  def main_results
    @main_results ||= @group.relay_results.order(:place)
  end

  def winner_time
    @winner_time ||= main_results.first&.time
  end

  # The leg `Result` rows of the top-N teams. The parent's `get_group_rang`
  # iterates these and sums each runner's `category_on_date(comp.date).points`.
  def rang_results
    Result
      .where(id: main_results.first(rang_top_teams).flat_map(&:results_id))
      .includes(membership: :runner)
  end

  def update_result_category(relay, category_id)
    relay.update!(category_id: category_id) if relay.category_id != category_id

    Result.where(id: relay.results_id).includes(membership: :runner).find_each do |leg|
      ResultProcessor
        .new({ category_id: category_id, runner_id: leg.runner.id }, leg)
        .update_result
    end

    category_id
  end

  def set_junior_category?(relay)
    competition_date = @group.competition.date
    Result.where(id: relay.results_id).includes(membership: :runner).all? do |leg|
      leg.runner.junior_runner?(competition_date)
    end
  end

  def min_results_size
    2
  end

  private

  def rang_top_teams
    legs = main_results.first&.results_id&.size.to_i
    return [ RANG_RUNNERS / legs, 1 ].max if legs.positive?

    RANG_TOP_TEAMS.fetch(@group.competition.distance_type, 4)
  end
end
