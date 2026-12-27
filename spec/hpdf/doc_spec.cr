describe Hpdf::Doc do
  it "can create a stream" do
    testdoc do |pdf|
      pdf.creator = "test"
      pdf.add_page
      stream = pdf.to_io
      stream.size.should eq 601
      stream.to_s[0..10].should eq "%PDF-1.3\n%\xB7"
    end
  end

  it "can set document properties" do
    testdoc do |pdf|
      pdf.pages_configuration = 899

      pdf.page_layout.should eq Hpdf::PageLayout::Default
      pdf.page_layout = Hpdf::PageLayout::TwoColumnLeft
      pdf.page_layout.should eq Hpdf::PageLayout::TwoColumnLeft

      pdf.page_mode.should eq Hpdf::PageMode::UseNone
      pdf.page_mode = Hpdf::PageMode::FullScreen
      pdf.page_mode.should eq Hpdf::PageMode::FullScreen
    end
  end

  it "can handle pages" do
    testdoc do |pdf|
      pdf.current_page.should be_nil

      last = pdf.add_page
      pdf.current_page.should eq last

      pdf.insert_page last
      pdf.current_page.should eq last
    end
  end

  it "can enable UTF encodings" do
    testdoc do |pdf|
      pdf.use_utf_encodings
    end
  end

  it "can handle base14 fonts" do
    testdoc do |pdf|
      Hpdf::Base14::All.each do |font_name|
        pdf.font font_name
      end
    end
  end

  it "can load afm fonts" do
    testdoc do |pdf|
      name = pdf.load_type1_font_from_file "spec/data/fonts/a010013l.afm",
        "spec/data/fonts/a010013l.pfb"
      name.should eq "URWGothicL-Book"
      pdf.font name
    end
  end

  it "can load ttf fonts" do
    testdoc do |pdf|
      name = pdf.load_tt_font_from_file "spec/data/fonts/Roboto-Black.ttf"
      name.should eq "Roboto-Black"
      pdf.font name
    end
  end

  it "can add a page label" do
    testdoc do |pdf|
      pdf.add_page_label(1, Hpdf::PageNumStyle::Decimal)
    end
  end

  # requires fonts only available on win32
  {% if flag?(:windows) %}
    it "can handle japanese fonts" do
      testdoc do |pdf|
        pdf.use_jp_fonts
      end

      Hpdf::JapaneseFonts::All.each do |font_name|
        pdf.font font_name
      end
    end
  {% end %}

  it "can get/set document attributes" do
    testdoc "doc-attributes" do |pdf|
      pdf.creation_date.should be_nil
      pdf.mod_date.should be_nil
      pdf.author.should be_nil
      # The library version installed is different
      # from OS to OS.
      ire = /Haru Free PDF Library 2./i
      ire.matches?(pdf.creator.not_nil!).should be_true
      pdf.title.should be_nil
      pdf.subject.should be_nil
      pdf.keywords.should be_nil

      pdf.creation_date = Time.local
      pdf.mod_date = Time.utc
      pdf.author = "Vincent"
      pdf.creator = "hpdf.cr"
      pdf.title = "About Hpdf"
      pdf.subject = "Programming"
      pdf.keywords = "Crystal,LibHaru"

      pdf.add_page
      pdf.creation_date.should_not be_nil
      pdf.mod_date.should_not be_nil
      pdf.author.should eq "Vincent"
      pdf.creator.should eq "hpdf.cr"
      pdf.title.should eq "About Hpdf"
      pdf.subject.should eq "Programming"
      pdf.keywords.should eq "Crystal,LibHaru"
    end
  end

  it "can encrypt documents" do
    testdoc "doc-password" do |pdf|
      page = pdf.add_page
      page.text Hpdf::Base14::Helvetica, 30 do
        page.text_out :center, :center, "Secret Document"
      end

      pdf.set_password_and_permission "test1234"
    end
  end

  # Without `@[Raises]` on the binding the compiler does not expect an exception
  # from a C call, and a `rescue` around `font` was ignored.
  it "raises errors that can be rescued and stays usable afterwards" do
    pdf = Hpdf::Doc.new
    pdf.add_page

    expect_raises(ArgumentError, "font") { pdf.font "NoSuchFont" }
    expect_raises(IO::Error, "Cannot open a file") do
      pdf.load_png_image_from_file "spec/data/missing.png"
    end

    pdf.add_page
    pdf.to_io.to_s[0..4].should eq "%PDF-"
  end

  it "can set dates with offsets that are not full hours" do
    pdf = Hpdf::Doc.new
    [19800, 34200, -12600, -16200, 3600, -18000].each do |offset|
      time = Time.local(2024, 1, 2, 3, 4, 5, location: Time::Location.fixed(offset))
      pdf.creation_date = time
      pdf.creation_date.should eq time
      pdf.creation_date.not_nil!.offset.should eq offset
    end
  end

  it "returns the current encoder" do
    pdf = Hpdf::Doc.new
    pdf.encoder.should be_nil
    pdf.encoder = "WinAnsiEncoding"
    pdf.encoder.not_nil!.name.should eq "WinAnsiEncoding"
    pdf.encoder.not_nil!.type.should eq Hpdf::EncoderType::SingleByte
    pdf.new_doc
    pdf.encoder.should be_nil
  end

  it "returns the byte type of an encoder" do
    pdf = Hpdf::Doc.new
    pdf.use_jp_encodings
    enc = pdf.find_encoder("90ms-RKSJ-H")
    text = Bytes[0x41, 0x82, 0xa0, 0]
    enc.type.should eq Hpdf::EncoderType::DoubleByte
    enc.writing_mode.should eq Hpdf::WritingMode::Horizontal
    enc.unicode(0x82a0).should eq 'あ'
    enc.byte_type(text, 0).should eq Hpdf::ByteType::Single
    enc.byte_type(text, 1).should eq Hpdf::ByteType::Lead
    enc.byte_type(text, 2).should eq Hpdf::ByteType::Trial
  end

  it "can load ttf fonts from a collection" do
    # a collection with one font: the header, then the font with its
    # table offsets moved by the size of the header
    ttf = File.open("spec/data/fonts/Roboto-Black.ttf", &.getb_to_end)
    be = IO::ByteFormat::BigEndian
    header = Bytes.new(16)
    "ttcf".to_slice.copy_to(header)
    be.encode(0x00010000_u32, header[4, 4])
    be.encode(1_u32, header[8, 4])
    be.encode(16_u32, header[12, 4])
    be.decode(UInt16, ttf[4, 2]).times do |i|
      field = ttf[12 + i * 16 + 8, 4]
      be.encode(be.decode(UInt32, field) + 16, field)
    end
    file = File.tempfile("hpdf", ".ttc") { |io| io.write header; io.write ttf }

    pdf = Hpdf::Doc.new
    pdf.load_tt_font_from_collection_file(file.path, 0).should eq "Roboto-Black"
    expect_raises(ArgumentError) { pdf.load_tt_font_from_collection_file(file.path, 1) }
  ensure
    file.try &.delete
  end

  it "names the problem if the page index is invalid" do
    pdf = Hpdf::Doc.new
    pdf.add_page
    expect_raises(ArgumentError, "page index") { pdf.page_by_index 3 }
  end
end
