require "rails_helper"

RSpec.describe ParserController, type: :controller do
  let(:admin_user) { FactoryBot.create(:user, :admin) }

  describe "authorization" do
    context "when signed out" do
      it "redirects GET #index to root" do
        get :index
        expect(response).to redirect_to(root_path)
      end

      it "redirects GET #iof_runners to root" do
        get :iof_runners
        expect(response).to redirect_to(root_path)
      end
    end

    context "when signed in as non-admin" do
      let(:non_admin) { FactoryBot.create(:user) }
      before { sign_in non_admin }

      it "redirects GET #index to root" do
        get :index
        expect(response).to redirect_to(root_path)
      end
    end

    context "when signed in as admin" do
      before { sign_in admin_user }

      it "permits GET #index" do
        get :index
        expect(response).to be_successful
      end
    end
  end

  describe "POST #file_results" do
    let(:competition) { Competition.create!(competition_name: "Cupa", date: Date.new(2026, 11, 8), distance_type: "Sprint") }
    let(:parser)      { instance_double(JsonParser, convert: competition) }

    before { sign_in admin_user }

    def upload(name, content)
      path = File.join(Dir.mktmpdir, name)
      File.write(path, content)
      Rack::Test::UploadedFile.new(path, "application/octet-stream")
    end

    it "imports a database-structured export with CompetitionJsonParser" do
      file = upload("competition.json", { "format" => CompetitionJsonExporter::FORMAT, "competition" => {}, "groups" => [] }.to_json)
      expect(CompetitionJsonParser).to receive(:new).with(a_string_ending_with(".json")).and_return(parser)

      post :file_results, params: { path: file }

      expect(response).to redirect_to(competition_url(competition))
    end

    it "imports a plain results JSON with JsonParser" do
      file = upload("results.json", { "title" => "Cupa", "date" => "08.11.2026", "groups" => [] }.to_json)
      expect(JsonParser).to receive(:new).with(a_string_ending_with(".json")).and_return(parser)

      post :file_results, params: { path: file }

      expect(response).to redirect_to(competition_url(competition))
    end

    it "imports an HTML protocol with HtmlParser" do
      file = upload("protocol.html", "<html></html>")
      expect(HtmlParser).to receive(:new).with(a_string_ending_with(".html")).and_return(parser)

      post :file_results, params: { path: file }

      expect(response).to redirect_to(competition_url(competition))
    end
  end
end
