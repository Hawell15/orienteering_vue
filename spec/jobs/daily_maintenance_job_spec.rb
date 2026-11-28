require "rails_helper"

RSpec.describe DailyMaintenanceJob, type: :job do
  let(:runners_parser) { instance_double(IofRunnersParser, convert: nil) }
  let(:results_parser) { instance_double(IofResultsParser, convert: nil) }

  before do
    allow(IofRunnersParser).to receive(:new).and_return(runners_parser)
    allow(IofResultsParser).to receive(:new).and_return(results_parser)
    allow(ExpiredCategoryJob).to receive(:perform_now)
    allow(RunnersCategoryCheck).to receive(:perform_now)
  end

  describe "#perform" do
    it "runs the WRE import, expiry and category check in order" do
      calls = []
      allow(runners_parser).to receive(:convert)         { calls << :wre_runners }
      allow(results_parser).to receive(:convert)         { calls << :wre_results }
      allow(ExpiredCategoryJob).to receive(:perform_now) { calls << :expired }
      allow(RunnersCategoryCheck).to receive(:perform_now) { calls << :category_check }

      described_class.new.perform

      expect(calls).to eq(%i[wre_runners wre_results expired category_check])
    end

    it "keeps going when a step fails and raises at the end" do
      allow(results_parser).to receive(:convert).and_raise(SocketError, "ranking.orienteering.org unreachable")

      expect { described_class.new.perform }
        .to raise_error(DailyMaintenanceJob::StepsFailed, /wre_results: SocketError: ranking\.orienteering\.org unreachable/)

      expect(ExpiredCategoryJob).to have_received(:perform_now)
      expect(RunnersCategoryCheck).to have_received(:perform_now)
    end

    it "runs only the requested steps" do
      described_class.new.perform([ :category_check ])

      expect(runners_parser).not_to have_received(:convert)
      expect(results_parser).not_to have_received(:convert)
      expect(ExpiredCategoryJob).not_to have_received(:perform_now)
      expect(RunnersCategoryCheck).to have_received(:perform_now)
    end
  end
end
