require "rails_helper"

RSpec.describe GroupCategoriesProcessor do
  let!(:club) { Club.find_or_create_by!(id: Club::DEFAULT_CLUB_ID) { |c| c.club_name = "Default" } }

  # Ensure the seeded categories carry the points the rang tables expect.
  let!(:cat1)  { Category.find(1).tap  { |c| c.update!(category_name: "MISRM", points: 300, validaty_period: 4) } }
  let!(:cat2)  { Category.find(2).tap  { |c| c.update!(category_name: "MSRM",  points: 200, validaty_period: 3) } }
  let!(:cat3)  { Category.find(3).tap  { |c| c.update!(category_name: "CMSRM", points: 150, validaty_period: 3) } }
  let!(:cat4)  { Category.find(4).tap  { |c| c.update!(category_name: "I",     points: 100, validaty_period: 2) } }
  let!(:cat5)  { Category.find(5).tap  { |c| c.update!(category_name: "II",    points:  50, validaty_period: 2) } }
  let!(:cat6)  { Category.find(6).tap  { |c| c.update!(category_name: "III",   points:  30, validaty_period: 2) } }
  let!(:cat7)  { Category.find(7).tap  { |c| c.update!(category_name: "I j",   points:  20, validaty_period: 2) } }
  let!(:cat10) { Category.find(10).tap { |c| c.update!(category_name: "f/c",   points:   0, validaty_period: 2) } }

  let!(:competition) do
    Competition.create!(
      competition_name: "Individual Classic",
      date:             Date.new(2026, 5, 2),
      distance_type:    "Sprint",
      country:          "Moldova"
    )
  end

  # A prior competition used solely to seed each runner's category history.
  # `get_group_rang` reads via `runner.category_on_date(comp.date)`, which
  # queries confirmed Results dated strictly before that date.
  let!(:prior_competition) do
    Competition.create!(competition_name: "Prior", date: competition.date - 6.months, distance_type: "Sprint")
  end
  let!(:prior_group) { Group.create!(competition: prior_competition, group_name: "PRIOR") }

  let!(:reduction_group)     { Group.find_or_create_by!(id: Group::REDUCTION_CATEGORY_GROUP_ID)         { |g| g.competition = competition; g.group_name = "REDUCTION" } }
  let!(:title_group)         { Group.find_or_create_by!(id: Group::TITLE_CATEGORY_ACHIEVEMENT_GROUP_ID) { |g| g.competition = competition; g.group_name = "TITLE" } }
  let!(:three_results_group) { Group.find_or_create_by!(id: Group::THREE_RESULTS_GROUP_ID)              { |g| g.competition = competition; g.group_name = "THREE" } }
  let!(:group)               { Group.create!(competition: competition, group_name: "M21", clasa: "4") }

  def make_runner(name:, yob: 1990, category: cat2)
    runner     = Runner.create!(club: club, runner_name: name, surname: "X", gender: "M", yob: yob, category: category, best_category: category, category_valid: Date.new(2099, 1, 1))
    membership = Membership.find_or_create_by!(runner: runner, club: club)

    # Seed prior confirmed result so `category_on_date(competition.date)` returns this category.
    Result.create!(
      group:           prior_group,
      membership:      membership,
      category:        category,
      date:            prior_competition.date,
      time:            3000,
      place:           1,
      status:          Result::CONFIRMED,
      skip_processing: true
    )

    runner
  end

  def make_result(runner, time:, place:)
    membership = Membership.find_or_create_by!(runner: runner, club: club)
    Result.create!(
      group:           group,
      membership:      membership,
      category_id:     Category::NO_CATEGORY_ID,
      date:            competition.date,
      time:            time,
      place:           place,
      status:          Result::CONFIRMED,
      skip_processing: true
    )
  end

  def make_results(count)
    count.times.map do |i|
      make_result(make_runner(name: "R#{i}"), time: 3600 + i * 30, place: i + 1)
    end
  end

  describe "#get_percent_hash" do
    it "returns category thresholds when the group has a clasa" do
      make_results(12)
      processor = described_class.new(group)
      group.update!(rang: processor.get_group_rang)

      expect(processor.get_percent_hash).not_to be_empty
    end

    it "returns an empty hash when the group has no clasa" do
      group.update!(clasa: nil)
      make_results(12)
      processor = described_class.new(group)
      group.update!(rang: processor.get_group_rang)

      expect(processor.get_percent_hash).to eq({})
    end

    it "returns an empty hash when clasa is a non-numeric label like 'Fara Categorii'" do
      group.update!(clasa: "Fara Categorii")
      make_results(12)
      processor = described_class.new(group)
      group.update!(rang: processor.get_group_rang)

      expect(processor.get_percent_hash).to eq({})
    end

    it "returns an empty hash when clasa is an empty string" do
      group.update!(clasa: "")
      make_results(12)
      processor = described_class.new(group)
      group.update!(rang: processor.get_group_rang)

      expect(processor.get_percent_hash).to eq({})
    end
  end

  describe "#get_rang_and_categories" do
    it "assigns earned categories when the group has a clasa" do
      make_results(12)

      described_class.new(group).get_rang_and_categories
      winner = group.results.order(:place).first.reload
      expect(winner.category_id).not_to eq(Category::NO_CATEGORY_ID)
    end

    it "does not assign categories when the group has no clasa" do
      group.update!(clasa: nil)
      make_results(12)

      described_class.new(group).get_rang_and_categories
      expect(group.results.reload.pluck(:category_id).uniq).to eq([ Category::NO_CATEGORY_ID ])
    end

    it "still computes the group rang when the group has no clasa" do
      group.update!(clasa: nil)
      make_results(12)

      described_class.new(group).get_rang_and_categories
      expect(group.reload.rang).to eq(2400) # 12 runners × 200 pts
    end
  end
end
