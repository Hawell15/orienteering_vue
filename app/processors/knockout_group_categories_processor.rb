# Sports categories for the final stage of a Knockout-Sprint ("Tabelul 3").
#
# Unlike the classic processor, which derives categories from the time behind
# the winner, a knockout final awards the category purely by final place, the
# group's rang and the age group. There are no time thresholds, so
# `get_percent_and_times` returns nothing for these groups.
class KnockoutGroupCategoriesProcessor < GroupCategoriesProcessor
  MS   = 2
  CMS  = 3
  I    = 4
  II   = 5
  III  = 6
  IJ   = 7
  IIJ  = 8
  IIIJ = 9
  NONE = Category::NO_CATEGORY_ID

  MAX_PLACE = 24

  # rubocop:disable Layout/LineLength
  TABLE = [
    { groups: %w[21E],            rang: 600..,     places: [ MS, MS, CMS, CMS, CMS, CMS, I, I, I, I, I, I, II, II, II, II, II, II, II, II, II, III, III, III ] },
    { groups: %w[21E],            rang: 300..599,  places: [ MS, CMS, CMS, I, I, I, I, I, II, II, II, II, II, II, II, II, III, III, III, III, III, III, III, III ] },
    { groups: %w[21E],            rang: 120..299,  places: [ CMS, CMS, CMS, I, I, I, I, I, II, II, II, II, II, II, II, II, III, III, III, III, III, III, III, III ] },
    { groups: %w[21E],            rang: 60..119,   places: [ I, I, I, I, II, II, II, II, II, II, II, II, III, III, III, III, III, III, III, III, IJ, IJ, IJ, IJ ] },
    { groups: %w[20],             rang: 110..,     places: [ CMS, CMS, CMS, I, I, I, II, II, II, II, II, II, II, II, III, III, III, III, III, III, III, III, III, III ] },
    { groups: %w[20],             rang: 60..109,   places: [ I, I, I, I, II, II, II, II, II, II, II, II, III, III, III, III, III, III, III, III, IJ, IJ, IJ, IJ ] },
    { groups: %w[18],             rang: 100..,     places: [ CMS, CMS, I, I, I, II, II, II, II, II, II, II, II, III, III, III, III, III, III, III, III, III, III, III ] },
    { groups: %w[18],             rang: 60..99,    places: [ I, I, I, I, II, II, II, II, II, II, II, II, III, III, III, III, III, III, III, III, IJ, IJ, IJ, IJ ] },
    { groups: %w[16],             rang: 90..,      places: [ CMS, I, I, I, II, II, II, II, II, II, II, II, III, III, III, III, III, III, III, III, III, III, III, III ] },
    { groups: %w[16],             rang: 60..89,    places: [ I, I, I, II, II, II, II, II, II, II, III, III, III, III, III, III, III, III, III, IJ, IJ, IJ, IJ, IJ ] },
    { groups: %w[21E 20 18 16],   rang: 20..59,    places: [ II, II, II, II, III, III, III, III, III, III, IJ, IJ, IJ, IJ, IJ, IJ, IJ, IJ, IJ, IJ, IIJ, IIJ, IIJ, IIJ ] },
    { groups: %w[14],             rang: 20..,      places: [ II, II, II, II, III, III, III, III, III, III, IJ, IJ, IJ, IJ, IJ, IJ, IJ, IJ, IJ, IJ, IIJ, IIJ, IIJ, IIJ ] },
    { groups: %w[20 18 16 14],    rang: 5..19,     places: [ IJ, IJ, IJ, IJ, IIJ, IIJ, IIJ, IIJ, IIJ, IIJ, IIJ, IIJ, IIIJ, IIIJ, IIIJ, IIIJ, IIIJ, IIIJ, IIIJ, IIIJ, NONE, NONE, NONE, NONE ] },
    { groups: %w[12],             rang: 5..,       places: [ IJ, IJ, IJ, IJ, IIJ, IIJ, IIJ, IIJ, IIJ, IIJ, IIJ, IIJ, IIIJ, IIIJ, IIIJ, IIIJ, IIIJ, IIIJ, IIIJ, IIIJ, NONE, NONE, NONE, NONE ] },
    { groups: %w[20 18 16 14 12], rang: 1..4,      places: [ IIJ, IIJ, IIJ, IIIJ, IIIJ, IIIJ, IIIJ, IIIJ, IIIJ, IIIJ, IIIJ, IIIJ, NONE, NONE, NONE, NONE, NONE, NONE, NONE, NONE, NONE, NONE, NONE, NONE ] },
    { groups: %w[10],             rang: 2..,       places: [ IIJ, IIJ, IIJ, IIIJ, IIIJ, IIIJ, IIIJ, IIIJ, IIIJ, IIIJ, IIIJ, IIIJ, NONE, NONE, NONE, NONE, NONE, NONE, NONE, NONE, NONE, NONE, NONE, NONE ] }
  ].freeze
  # rubocop:enable Layout/LineLength

  # Group names → table age group. "M21", "W21E", "MELITE", "MA" (Elite final A)
  # all mean the elite column; "MB" (final B), veterans and open groups have no
  # knockout categories.
  ELITE_SUFFIXES = %w[21 21E ELITE E A].freeze
  AGE_SUFFIXES   = %w[20 18 16 14 12 10].freeze

  def self.age_group(group_name)
    suffix = group_name.to_s.upcase.delete(" ").sub(/\A[MW]/, "")

    return "21E" if ELITE_SUFFIXES.include?(suffix)
    return suffix if AGE_SUFFIXES.include?(suffix)

    nil
  end

  def self.category_id_for(age_group:, rang:, place:)
    column = TABLE.detect { |row| row[:groups].include?(age_group) && row[:rang].cover?(rang.to_i) }
    return NONE unless column
    return NONE unless (1..MAX_PLACE).cover?(place.to_i)

    column[:places][place.to_i - 1]
  end

  # No time thresholds in a knockout final.
  def get_percent_hash
    {}
  end

  def get_percent_and_times
    []
  end

  def get_category_id(res, _time_hash)
    return NONE unless categories_enabled?

    category_id = self.class.category_id_for(age_group: age_group, rang: @group.rang, place: res.place)
    category_id = cap_by_clasa(category_id)
    category_id = NONE if category_id > III && !set_junior_category?(res)

    category_id
  end

  private

  # Mirrors the classic processor's guards: an admin enables categories by
  # giving the group a numeric clasa, and tiny finals earn nothing.
  def categories_enabled?
    @group.clasa.to_i >= 1 && main_results.size >= min_results_size
  end

  def age_group
    @age_group ||= self.class.age_group(@group.group_name)
  end

  # The group's clasa is the best category the competition may award (2 = MSRM,
  # 3 = CMSRM, 4 = I, ...), as in the classic processor; anything better from
  # the table is lowered to it. Category ids grow as categories get worse.
  def cap_by_clasa(category_id)
    return category_id if category_id == NONE

    [ category_id, @group.clasa.to_i ].max
  end
end
