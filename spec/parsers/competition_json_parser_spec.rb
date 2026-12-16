require "rails_helper"

RSpec.describe CompetitionJsonParser do
  let!(:club) { Club.find_or_create_by!(id: Club::DEFAULT_CLUB_ID) { |c| c.club_name = "Default" } }

  def write_json(data)
    file = Tempfile.new([ "competition", ".json" ])
    file.write(JSON.generate(data))
    file.rewind
    file.path
  end

  def runner_json(runner, **overrides)
    { "id" => runner.id, "wre_id" => runner.wre_id, "runner_name" => runner.runner_name, "surname" => runner.surname,
      "yob" => runner.yob, "gender" => runner.gender, "club" => runner.club.club_name }.merge(overrides)
  end

  def export_json(results: [], competition: {}, group: {})
    {
      "format" => CompetitionJsonExporter::FORMAT, "version" => 1, "exported_at" => "2026-12-16T10:00:00Z",
      "competition" => { "competition_name" => "Cupa Toamnei", "date" => "2026-11-08", "location" => "Chițcani",
                         "country" => "Moldova", "distance_type" => "Lungă", "wre_id" => nil, "ecn" => true }.merge(competition),
      "groups" => [ { "group_name" => "M21E", "ecn_coeficient" => 2.0, "rang" => 120, "clasa" => nil, "results" => results }.merge(group) ]
    }
  end

  def result_json(runner_json, place:, time:, **overrides)
    { "place" => place, "time" => time, "category_id" => Category::NO_CATEGORY_ID, "status" => "unconfirmed",
      "ecn_points" => 100.0, "wre_points" => nil, "club" => "CS Galata", "runner" => runner_json }.merge(overrides)
  end

  let!(:runner) { Runner.create!(club: club, runner_name: "Pleșcan", surname: "Aurel", gender: "M", yob: 1991) }

  describe ".matches?" do
    it "is true for an exported competition" do
      expect(described_class.matches?(write_json(export_json))).to be true
    end

    it "is false for a plain results JSON, an array and an unparsable file" do
      expect(described_class.matches?(write_json("title" => "x", "groups" => []))).to be false
      expect(described_class.matches?(write_json([ 1 ]))).to be false
      file = Tempfile.new([ "broken", ".json" ])
      file.write("{not json")
      file.rewind
      expect(described_class.matches?(file.path)).to be false
    end
  end

  describe "#convert" do
    it "raises on a file of another format" do
      expect { described_class.new(write_json("title" => "x")).convert }.to raise_error(ArgumentError, /not a/)
    end

    it "creates the competition with all exported fields, the ECN flag and the group attributes" do
      competition = described_class.new(write_json(export_json)).convert

      expect(competition.attributes.slice("competition_name", "date", "location", "country", "distance_type", "ecn"))
        .to eq("competition_name" => "Cupa Toamnei", "date" => Date.new(2026, 11, 8), "location" => "Chițcani",
               "country" => "Moldova", "distance_type" => "Lungă", "ecn" => true)
      group = competition.groups.sole
      expect(group.attributes.slice("group_name", "ecn_coeficient", "rang")).to eq("group_name" => "M21E", "ecn_coeficient" => 2.0, "rang" => 120)
    end

    it "attaches a result by runner id when the id names the same person" do
      json = export_json(results: [ result_json(runner_json(runner), place: 1, time: 6750, "ecn_points" => 200.0) ])
      competition = described_class.new(write_json(json)).convert

      result = competition.groups.sole.results.sole
      expect(result.runner).to eq(runner)
      expect(result.attributes.slice("place", "time", "ecn_points", "category_id", "status"))
        .to eq("place" => 1, "time" => 6750, "ecn_points" => 200.0, "category_id" => Category::NO_CATEGORY_ID, "status" => "unconfirmed")
      expect(result.membership.club.club_name).to eq("CS Galata")
    end

    it "does not trust an id that names a different person and matches by name instead" do
      other = Runner.create!(club: club, runner_name: "Fomiciov", surname: "Anatoli", gender: "M", yob: 1997)
      json  = export_json(results: [ result_json(runner_json(runner, "id" => other.id), place: 1, time: 6750) ])

      competition = described_class.new(write_json(json)).convert

      expect(competition.groups.sole.results.sole.runner).to eq(runner)
      expect(other.reload.results).to be_empty
    end

    it "creates a runner with the exported attributes when nothing matches" do
      json = export_json(results: [ result_json(
        { "id" => 999_999, "wre_id" => nil, "runner_name" => "Nou", "surname" => "Sportiv", "yob" => 2010, "gender" => "W", "club" => "CS Nou" },
        place: 1, time: 1000
      ) ])

      expect { described_class.new(write_json(json)).convert }.to change(Runner, :count).by(1)

      created = Runner.order(:id).last
      expect(created.attributes.slice("runner_name", "surname", "yob", "gender")).to eq("runner_name" => "Nou", "surname" => "Sportiv", "yob" => 2010, "gender" => "W")
      expect(created.club.club_name).to eq("CS Nou")
      expect(created.id).not_to eq(999_999)
    end

    it "does not duplicate results on a second upload" do
      json = export_json(results: [ result_json(runner_json(runner), place: 1, time: 6750) ])
      path = write_json(json)

      first  = described_class.new(path).convert
      second = described_class.new(path).convert

      expect(second).to eq(first)
      expect(Result.count).to eq(1)
    end

    it "rolls everything back when a result is invalid" do
      json = export_json(results: [ result_json(runner_json(runner), place: 1, time: 6750, "category_id" => 999) ])

      expect { described_class.new(write_json(json)).convert }.to raise_error(ActiveRecord::RecordInvalid)
      expect(Competition.count).to eq(0)
    end
  end
end
