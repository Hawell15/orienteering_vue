require "rails_helper"

RSpec.describe CompetitionJsonExporter do
  let!(:club)       { Club.find_or_create_by!(id: Club::DEFAULT_CLUB_ID) { |c| c.club_name = "Default" } }
  let!(:other_club) { Club.create!(club_name: "CS Galata") }
  let(:competition) do
    Competition.create!(competition_name: "Cupa Toamnei", date: Date.new(2026, 11, 8), location: "Chițcani",
                        country: "Moldova", distance_type: "Lungă", ecn: true)
  end
  let!(:group_w) { Group.create!(competition: competition, group_name: "W21E", ecn_coeficient: 2.0, rang: 120, clasa: "4") }
  let!(:group_m) { Group.create!(competition: competition, group_name: "M21E", ecn_coeficient: 1.5) }
  let(:runner) do
    Runner.create!(club: other_club, runner_name: "Pleșcan", surname: "Aurel", gender: "M", yob: 1991, wre_id: 22053)
  end
  let(:membership) { Membership.create!(runner: runner, club: club) }
  let!(:result) do
    Result.create!(group: group_m, membership: membership, category_id: Category::NO_CATEGORY_ID, place: 2, time: 8769,
                   ecn_points: 154.2, status: Result::UNCONFIRMED, skip_processing: true)
  end
  let!(:winner) do
    Result.create!(group: group_m, membership: Membership.create!(runner: Runner.create!(club: club, runner_name: "Fomiciov", surname: "Anatoli", gender: "M", yob: 1997), club: club),
                   category_id: Category::NO_CATEGORY_ID, place: 1, time: 6750, ecn_points: 200.0, skip_processing: true)
  end
  let!(:child_result) do
    Result.create!(group: group_m, membership: membership, category_id: Category::NO_CATEGORY_ID, place: 2, time: 8769,
                   parent_result_id: result.id, skip_processing: true)
  end

  subject(:data) { described_class.new(competition).to_h }

  it "marks the format and version" do
    expect(data["format"]).to eq(described_class::FORMAT)
    expect(data["version"]).to eq(described_class::VERSION)
    expect(data["exported_at"]).to be_present
  end

  it "exports the competition attributes" do
    expect(data["competition"]).to eq(
      "competition_name" => "Cupa Toamnei", "date" => Date.new(2026, 11, 8), "location" => "Chițcani",
      "country" => "Moldova", "distance_type" => "Lungă", "wre_id" => nil, "ecn" => true
    )
  end

  it "exports the groups ordered by name with their attributes" do
    expect(data["groups"].map { |g| g["group_name"] }).to eq(%w[M21E W21E])
    expect(data["groups"].last.except("results")).to eq("group_name" => "W21E", "ecn_coeficient" => 2.0, "rang" => 120, "clasa" => "4")
    expect(data["groups"].last["results"]).to eq([])
  end

  it "exports results ordered by place with club and runner" do
    results = data["groups"].first["results"]
    expect(results.map { |r| r["place"] }).to eq([ 1, 2 ])
    expect(results.last).to eq(
      "place" => 2, "time" => 8769, "category_id" => Category::NO_CATEGORY_ID, "status" => "unconfirmed",
      "ecn_points" => 154.2, "wre_points" => nil, "club" => "Default",
      "runner" => { "id" => runner.id, "wre_id" => 22053, "runner_name" => "Pleșcan", "surname" => "Aurel",
                    "yob" => 1991, "gender" => "M", "club" => "CS Galata" }
    )
  end

  it "skips child results created by the categorizer" do
    ids = data["groups"].first["results"].map { |r| r["place"] }
    expect(ids.count(2)).to eq(1)
  end

  it "refuses relay competitions" do
    competition.update!(distance_type: "Ștafetă clasică")
    expect { data }.to raise_error(ArgumentError, /relay/)
  end

  describe "#write" do
    it "writes pretty JSON that parses back" do
      path = Tempfile.new([ "export", ".json" ]).path
      described_class.new(competition).write(path)
      parsed = JSON.parse(File.read(path))
      expect(parsed["competition"]["date"]).to eq("2026-11-08")
      expect(parsed["groups"].size).to eq(2)
    end
  end
end
