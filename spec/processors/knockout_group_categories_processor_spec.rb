require "rails_helper"

RSpec.describe KnockoutGroupCategoriesProcessor do
  let!(:club) { Club.find_or_create_by!(id: Club::DEFAULT_CLUB_ID) { |c| c.club_name = "Default" } }

  let!(:cat2)  { Category.find(2).tap  { |c| c.update!(category_name: "MSRM",  points: 100, validaty_period: 3) } }
  let!(:cat3)  { Category.find(3).tap  { |c| c.update!(category_name: "CMSRM", points:  30, validaty_period: 3) } }
  let!(:cat4)  { Category.find(4).tap  { |c| c.update!(category_name: "I",     points:  10, validaty_period: 2) } }
  let!(:cat5)  { Category.find(5).tap  { |c| c.update!(category_name: "II",    points:   4, validaty_period: 2) } }
  let!(:cat6)  { Category.find(6).tap  { |c| c.update!(category_name: "III",   points:   2, validaty_period: 2) } }
  let!(:cat7)  { Category.find(7).tap  { |c| c.update!(category_name: "I j",   points:   1, validaty_period: 2) } }
  let!(:cat10) { Category.find(10).tap { |c| c.update!(category_name: "f/c",   points:   0, validaty_period: 2) } }

  let!(:competition) do
    Competition.create!(competition_name: "CRM KO", date: Date.new(2026, 10, 3), distance_type: "Knock-out Sprint", country: "Moldova")
  end
  let!(:prior_competition) { Competition.create!(competition_name: "Prior", date: competition.date - 6.months, distance_type: "Sprint") }
  let!(:prior_group)       { Group.create!(competition: prior_competition, group_name: "PRIOR") }

  let!(:reduction_group)     { Group.find_or_create_by!(id: Group::REDUCTION_CATEGORY_GROUP_ID)         { |g| g.competition = competition; g.group_name = "REDUCTION" } }
  let!(:title_group)         { Group.find_or_create_by!(id: Group::TITLE_CATEGORY_ACHIEVEMENT_GROUP_ID) { |g| g.competition = competition; g.group_name = "TITLE" } }
  let!(:three_results_group) { Group.find_or_create_by!(id: Group::THREE_RESULTS_GROUP_ID)              { |g| g.competition = competition; g.group_name = "THREE" } }
  let!(:group)               { Group.create!(competition: competition, group_name: "MA", clasa: "2") }

  def make_runner(name:, yob: 1990, category: cat4)
    runner     = Runner.create!(club: club, runner_name: name, surname: "X", gender: "M", yob: yob, category: category, best_category: category, category_valid: Date.new(2099, 1, 1))
    membership = Membership.find_or_create_by!(runner: runner, club: club)

    Result.create!(
      group: prior_group, membership: membership, category: category, date: prior_competition.date,
      time: 3000, place: 1, status: Result::CONFIRMED, skip_processing: true
    )

    runner
  end

  def make_result(runner, place:, time: 600 + place)
    membership = Membership.find_or_create_by!(runner: runner, club: club)
    Result.create!(
      group: group, membership: membership, category_id: Category::NO_CATEGORY_ID, date: competition.date,
      time: time, place: place, status: Result::CONFIRMED, skip_processing: true
    )
  end

  def make_results(count, yob: 1990, category: cat4)
    count.times.map { |i| make_result(make_runner(name: "R#{i}", yob: yob, category: category), place: i + 1) }
  end

  describe ".age_group" do
    it "maps elite spellings to 21E and youth groups to their age" do
      expect(described_class.age_group("M21")).to eq("21E")
      expect(described_class.age_group("W21E")).to eq("21E")
      expect(described_class.age_group("MELITE")).to eq("21E")
      expect(described_class.age_group("MA")).to eq("21E")
      expect(described_class.age_group("W20")).to eq("20")
      expect(described_class.age_group("M10")).to eq("10")
    end

    it "returns nil for groups outside the table" do
      expect(described_class.age_group("MB")).to be_nil
      expect(described_class.age_group("M35")).to be_nil
      expect(described_class.age_group("OPEN")).to be_nil
    end
  end

  describe ".category_id_for" do
    it "reads the elite columns by rang band" do
      expect(described_class.category_id_for(age_group: "21E", rang: 650, place: 1)).to eq(2)   # MS
      expect(described_class.category_id_for(age_group: "21E", rang: 650, place: 3)).to eq(3)   # CMS
      expect(described_class.category_id_for(age_group: "21E", rang: 300, place: 2)).to eq(3)   # CMS
      expect(described_class.category_id_for(age_group: "21E", rang: 299, place: 1)).to eq(3)   # CMS
      expect(described_class.category_id_for(age_group: "21E", rang: 119, place: 1)).to eq(4)   # I
      expect(described_class.category_id_for(age_group: "21E", rang: 119, place: 21)).to eq(7)  # I j
      expect(described_class.category_id_for(age_group: "21E", rang: 59, place: 1)).to eq(5)    # II
    end

    it "reads the youth columns, including the merged low-rang columns" do
      expect(described_class.category_id_for(age_group: "20", rang: 110, place: 1)).to eq(3)   # CMS
      expect(described_class.category_id_for(age_group: "18", rang: 100, place: 3)).to eq(4)   # I
      expect(described_class.category_id_for(age_group: "16", rang: 89, place: 4)).to eq(5)    # II
      expect(described_class.category_id_for(age_group: "16", rang: 89, place: 20)).to eq(7)   # I j
      expect(described_class.category_id_for(age_group: "14", rang: 20, place: 11)).to eq(7)   # I j
      expect(described_class.category_id_for(age_group: "14", rang: 19, place: 1)).to eq(7)    # I j
      expect(described_class.category_id_for(age_group: "12", rang: 5, place: 13)).to eq(9)    # III j
      expect(described_class.category_id_for(age_group: "12", rang: 4, place: 1)).to eq(8)     # II j
      expect(described_class.category_id_for(age_group: "10", rang: 2, place: 4)).to eq(9)     # III j
      expect(described_class.category_id_for(age_group: "10", rang: 2, place: 13)).to eq(10)   # none
    end

    it "gives nothing outside the table" do
      expect(described_class.category_id_for(age_group: "21E", rang: 59, place: 25)).to eq(10)
      expect(described_class.category_id_for(age_group: "21E", rang: 10, place: 1)).to eq(10)
      expect(described_class.category_id_for(age_group: "14", rang: 0, place: 1)).to eq(10)
      expect(described_class.category_id_for(age_group: nil, rang: 650, place: 1)).to eq(10)
      expect(described_class.category_id_for(age_group: "21E", rang: 650, place: 0)).to eq(10)
    end
  end

  describe "#get_rang_and_categories" do
    it "assigns categories by place from the table, ignoring times" do
      make_results(6) # six runners with category I (10 pts each) => rang 60 => elite 60..119 column

      described_class.new(group).get_rang_and_categories

      expect(group.reload.rang).to eq(60)
      expect(group.results.order(:place).pluck(:category_id)).to eq([ 4, 4, 4, 4, 5, 5 ])
    end

    it "caps the table category at the group's clasa" do
      group.update!(clasa: "4")
      make_results(6, category: cat2) # 6 x 100 pts => rang 600 => MS, MS, CMS, CMS, CMS, CMS by table

      described_class.new(group).get_rang_and_categories

      expect(group.reload.rang).to eq(600)
      expect(group.results.order(:place).pluck(:category_id)).to eq([ 4, 4, 4, 4, 4, 4 ])
    end

    it "awards MSRM when the clasa allows it" do
      group.update!(clasa: "2")
      make_results(6, category: cat2)

      described_class.new(group).get_rang_and_categories

      expect(group.results.order(:place).pluck(:category_id)).to eq([ 2, 2, 3, 3, 3, 3 ])
    end

    it "does not assign categories when the group has no clasa" do
      group.update!(clasa: nil)
      make_results(6)

      described_class.new(group).get_rang_and_categories

      expect(group.reload.rang).to eq(60)
      expect(group.results.pluck(:category_id).uniq).to eq([ Category::NO_CATEGORY_ID ])
    end

    it "does not assign categories to fewer than three finalists" do
      make_results(2)

      described_class.new(group).get_rang_and_categories

      expect(group.results.pluck(:category_id).uniq).to eq([ Category::NO_CATEGORY_ID ])
    end

    it "gives junior categories only to junior runners" do
      group.update!(group_name: "M14")
      make_results(3, yob: 1990, category: cat5) # 3 x 4 pts => rang 12 => 14 column 5..19 => I j for places 1-4
      make_result(make_runner(name: "Junior", yob: 2013, category: cat5), place: 4)

      described_class.new(group).get_rang_and_categories

      expect(group.results.order(:place).pluck(:category_id)).to eq([ 10, 10, 10, 7 ])
    end
  end

  describe "#get_percent_and_times" do
    it "has no time thresholds" do
      make_results(6)
      expect(described_class.new(group).get_percent_and_times).to eq([])
    end
  end
end
