# Runs the morning maintenance in a fixed order (see config/recurring.yml):
#
#   1. WRE ranking + results import (adds new WRE results and ranking data)
#   2. ExpiredCategoryJob (creates reduction results and notifies Telegram)
#   3. RunnersCategoryCheck (recomputes every runner's category from results)
#
# The order matters: RunnersCategoryCheck would silently demote lapsed
# runners itself, leaving ExpiredCategoryJob nothing to report, so expiry
# runs first. Each step is isolated: one failing does not stop the others,
# and the job fails at the end so Solid Queue records the error.
class DailyMaintenanceJob < ApplicationJob
  queue_as :default

  STEPS = {
    wre_runners:    -> { IofRunnersParser.new.convert },
    wre_results:    -> { IofResultsParser.new.convert },
    expired:        -> { ExpiredCategoryJob.perform_now },
    category_check: -> { RunnersCategoryCheck.perform_now }
  }.freeze

  class StepsFailed < StandardError; end

  def perform(steps = STEPS.keys)
    failures = Array(steps).filter_map do |name|
      run_step(name)
    end

    return if failures.empty?

    raise StepsFailed, failures.map { |name, error| "#{name}: #{error.class}: #{error.message}" }.join("; ")
  end

  private

  def run_step(name)
    Rails.logger.info("DailyMaintenanceJob: #{name} started")
    STEPS.fetch(name.to_sym).call
    Rails.logger.info("DailyMaintenanceJob: #{name} finished")
    nil
  rescue StandardError => e
    Rails.logger.error("DailyMaintenanceJob: #{name} failed: #{e.class}: #{e.message}")
    [ name, e ]
  end
end
