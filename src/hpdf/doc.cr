require "./helper"
require "./libharu"

module Hpdf
  class Doc
    include Helper

    # Owns the libharu HPDF_Doc handle's lifetime. Held by `Doc` and only by
    # `Doc`, so it is never part of the `Doc <-> Page` reference cycle.
    # Concentrating the finalizer here lets `Doc` itself stay non-finalizable,
    # which avoids Boehm's "Finalization cycle involving (???)" warning.
    private class Owner
      # *handle* is read by the error handler, which only gets a pointer from C.
      # The reference keeps it alive.
      def initialize(@doc : LibHaru::Doc, @handle : Pointer(LibHaru::Doc))
      end

      def to_unsafe
        @doc
      end

      def finalize
        LibHaru.free(@doc)
      end
    end

    @owner : Owner
    @pages : Array(Page)
    @encoder_name : String?

    def initialize
      handle = Pointer(LibHaru::Doc).malloc(1)
      doc = LibHaru.new(->(error_no, detail_no, user_data) {
        # libharu refuses all further calls until the error is reset
        pdf = user_data.as(LibHaru::Doc*).value
        LibHaru.reset_error(pdf) if pdf
        raise Hpdf.errcode(error_no, detail_no)
      }, handle.as(Void*))
      unless doc
        raise Error.new("error: cannot create PdfDoc object")
      end
      handle.value = doc
      @owner = Owner.new(doc, handle)
      @pages = Array(Page).new
    end

    def to_unsafe
      @owner.to_unsafe
    end

    # resets the document to a fresh state, clearing all pages and content.
    def new_doc
      LibHaru.new_doc(self)
      @pages.clear
    end

    # saves the current document to a file.
    def save_to_file(path : String)
      LibHaru.save_to_file(self, path)
    end

    # writes the document to an in memory IO object.
    # This will require memory for the size of the document.
    def to_io : IO
      stream = IO::Memory.new
      slice = Bytes.new(4096)

      LibHaru.save_to_stream(self)

      loop do
        size = slice.size.to_u32
        LibHaru.read_from_stream(self, slice, pointerof(size))
        break if size == 0
        stream.write(slice[0...size])
      end

      LibHaru.reset_stream(self)

      stream.rewind
      stream
    end

    # In the default setting, a `Doc` object has one "Pages" object as root
    # of pages. All "Page" objects are created as a kid of the "Pages" object.
    # Since a "Pages" object can own only 8191 kids objects, the maximum number
    # of pages are 8191 page.
    #
    # ![http://libharu.sourceforge.net/image/figure7.png](http://libharu.sourceforge.net/image/figure7.png)
    #
    # Additionally, the state that there are a lot of  "Page" object under one
    # "Pages" object is not good, because it causes performance degradation of
    # a viewer application.
    #
    # An application can change the setting of a pages tree by invoking
    # `pages_configuration=` . If *page_per_pages* parameter is set to more than
    #  zero, a two-tier pages tree is created. A root "Pages" object can own
    # 8191 "Pages" object, and each lower "Pages" object can own
    # *page_per_pages* "Page" objects. As a result, the maximum number of pages
    # becomes 8191 * *page_per_pages* page.
    #
    # ![http://libharu.sourceforge.net/image/figure8.png](http://libharu.sourceforge.net/image/figure8.png)
    #
    # An application cannot invoke `pages_configuration=` after a page is added
    # to document.
    def pages_configuration=(page_per_pages : Number)
      LibHaru.set_pages_configuration(self, page_per_pages)
    end

    # sets how the page should be displayed. If this attribute is not set, the
    # setting of the viewer application is used.
    def page_layout=(layout : PageLayout)
      LibHaru.set_page_layout(self, layout)
    end

    # the current setting for page layout.
    def page_layout : PageLayout
      PageLayout.new LibHaru.get_page_layout(self).to_i32
    end

    # sets how the document should be displayed.
    def page_mode=(mode : PageMode)
      LibHaru.set_page_mode(self, mode)
    end

    # the current setting for page mode.
    def page_mode : PageMode
      PageMode.new LibHaru.get_page_mode(self).to_i32
    end

    # gets the viewer preferences bitmask for the document.
    def viewer_preference : ViewerPreference
      ViewerPreference.new(LibHaru.get_viewer_preference(self))
    end

    # sets the viewer preferences that control PDF viewer UI behaviour on open.
    #
    # * *preference* one or more `ViewerPreference` flags combined with `|`.
    def viewer_preference=(preference : ViewerPreference)
      LibHaru.set_viewer_preference(self, preference.value)
    end

    # set the first page to appear when a document is opened.
    def open_action=(dst : Destination)
      LibHaru.set_open_action(self, dst)
    end

    # the handle of current page object.
    def current_page : Page?
      return if @pages.empty?
      cp = LibHaru.get_current_page(self)
      @pages.find do |page|
        page.to_unsafe == cp
      end
    end

    # creates a new page and adds it after the last page of a document.
    def add_page : Page
      page = Page.new(LibHaru.add_page(self), self)
      @pages << page
      page
    end

    # creates a new page and inserts it just before the specified `page`.
    def insert_page(page : Page) : Page
      idx = @pages.index!(page)
      new_page = Page.new(LibHaru.insert_page(self, page), self)
      @pages.insert index: idx, object: new_page
      new_page
    end

    # returns the page at the given 0-based *index*.
    # Returns the existing tracked `Page` wrapper if one is found for the handle,
    # preserving font and encoding state set on the original object.
    def page_by_index(index : Int) : Page
      handle = LibHaru.get_page_by_index(self, uint(index))
      @pages.find { |page| page.to_unsafe == handle } || Page.new(handle, self)
    end

    # gets the handle of a corresponding font object by specified name and encoding.
    def font(name : String, encoding enc : String? = nil)
      if enc
        Font.new(LibHaru.get_font(self, name, enc), self)
      else
        Font.new(LibHaru.get_font(self, name, nil), self)
      end
    end

    # loads a type1 font from an external file and register it to a document object.
    # Returns the name of a font.
    #
    # * *afm_file* path of an AFM file.
    # * *data_file* path of a PFA/PFB file. If it is `nil`, the gryph data of font file is not embedded to a PDF file.
    def load_type1_font_from_file(afm_file : String, data_file : String? = nil) : String
      String.new(LibHaru.load_type1_font_from_file(self, afm_file, data_file))
    end

    # loads a TrueType font from an external file and register it to a document object.
    # Returns the name of a font.
    #
    # * *file_name* path of a TrueType font file (.ttf).
    # * *embedding* this parameter is set to `true`, the glyph data of the font is embedded, otherwise only the matrix data is included in PDF file.
    def load_tt_font_from_file(file_name : String, embedding : Bool = true)
      String.new(LibHaru.load_tt_font_from_file(self, file_name, bool(embedding)))
    end

    # loads a TrueType font from an TrueType collection file and register it to a document object.
    # Returns the name of a font.
    #
    # * *file_name* path of a TrueType font collection file (.ttc).
    # * *index* index of font that wants to be loaded.
    # * *embedding* this parameter is set to `true`, the glyph data of the font is embedded, otherwise only the matrix data is included in PDF file.
    def load_tt_font_from_collection_file(file_name : String, index : Number, embedding : Bool = true) : String
      String.new(LibHaru.load_tt_font_from_file2(self, file_name, uint(index), bool(embedding)))
    end

    # loads a TrueType font from a file path or a `Bytes` buffer and returns
    # the font name. The font name can be passed to `Doc#font`.
    #
    # * *source* a file path (`String` or `Path`) or raw font data (`Bytes`).
    # * *embedding* if `true` the glyph data is embedded in the PDF.
    def load_tt_font(source : String | Path, embedding : Bool = true) : String
      String.new(LibHaru.load_tt_font_from_file(self, source.to_s, bool(embedding)))
    end

    # :ditto:
    def load_tt_font(source : Bytes, embedding : Bool = true) : String
      String.new(LibHaru.load_tt_font_from_mem(self, source.to_unsafe, uint(source.size), bool(embedding)))
    end

    # adds a page labeling range for the document.
    #
    # * *page_num* the first page that applies this labeling range.
    # * *style* the numbering style.
    # * *first_page* the first page number in this range.
    # * *prefix* the prefix for the page label.
    def add_page_label(page_num : Number, style : PageNumStyle, *, first_page = 1, prefix : String? = nil)
      LibHaru.add_page_label(self, page_num, style, first_page, prefix)
    end

    # enables Japanese fonts. After `use_jp_fonts` is called, an application
    # can use the following Japanese fonts: `JapaneseFonts::All`
    def use_jp_fonts
      LibHaru.use_jp_fonts(self)
    end

    # enables Japanese fonts. After `use_kr_fonts` is called, an application
    # can use the following Korean fonts: `KoreanFonts::All`
    def use_kr_fonts
      LibHaru.use_kr_fonts(self)
    end

    # enables Japanese fonts. After `use_cns_fonts` is called, an application
    # can use the following simplified Chinese fonts: `ChineseSimplifiedFonts::All`
    def use_cns_fonts
      LibHaru.use_cns_fonts(self)
    end

    # enables Japanese fonts. After `use_jp_fonts` is called, an application
    # can use the following traditional Chinese fonts: `ChineseTraditionalFonts::All`
    def use_cnt_fonts
      LibHaru.use_cnt_fonts(self)
    end

    # creates a new outline object.
    #
    # * *title* the caption of the outline object.
    # * *parent* the handle of an outline object which comes to the
    #   parent of the created outline object.
    #   If this parameter is 'nil', The outline is created as a root outline.
    # * *encoder* the handle of an encoding object applied to the title.
    #   If 'nil' is set, `current_encoder` is used.
    def create_outline(title : String, *, parent : Outline? = nil,
                       encoder : Encoder? = nil) : Outline
      Outline.new(LibHaru.create_outline(self, parent, title, encoder), self)
    end

    # finds the handle of a corresponding encoder object by
    # specified encoding name.
    #
    # * *name* specify a valid encoding name, see `Encodings`
    def find_encoder(name : String) : Encoder
      Encoder.new(name, LibHaru.get_encoder(self, name), self)
    end

    # gets the handle of the current encoder of the document object.
    # The current encoder is set by invoking `encoder=` and it is used
    # to processing a text when an application changes document attributes.
    # The default value of it is 'nil'.
    def encoder : Encoder?
      v = LibHaru.get_current_encoder(self)
      name = @encoder_name
      Encoder.new(name, v, self) if name && !v.null?
    end

    # sets the current encoder for the document.
    #
    # * *encoding_name* the name of an encoding. (See `Encodings`)
    def encoder=(encoding_name : String)
      LibHaru.set_current_encoder(self, encoding_name)
      @encoder_name = encoding_name
    end

    # see `encoder=`.
    def encoder=(enc : Encoder)
      self.encoder = enc.name
    end

    # enables Japanese encodings. After `use_jp_encodings` is involed,
    # an application can use the following Japanese encodings.
    def use_jp_encodings
      LibHaru.use_jp_encodings(self)
    end

    # enables Korean encodings. After `use_kr_encodings`
    # is involed, an application can use the following Korean encodings.
    def use_kr_encodings
      LibHaru.use_kr_encodings(self)
    end

    # enables simplified Chinese encodings. After `use_cns_encodings`
    # is involed, an application can use the following simplified
    # Chinese encodings.
    def use_cns_encodings
      LibHaru.use_cns_encodings(self)
    end

    # enables traditional Chinese encodings. After `use_cnt_encodings`
    # is involed, an application can use the following traditional
    # Chinese encodings.
    def use_cnt_encodings
      LibHaru.use_cnt_encodings(self)
    end

    # enables UTF-8 encoding support. After `use_utf_encodings` is invoked,
    # the document can use UTF-8 encoded text with compatible encoders.
    def use_utf_encodings
      LibHaru.use_utf_encodings(self)
    end

    # loads an external png image file.
    #
    # * *file_name* path to a PNG image file.
    # * *lazy* if `true` does not load whole data immediately (only size and color properties
    #   is loaded). The main data is loaded just before the image object is written
    #   to PDF, and the loaded data is deleted immediately.
    def load_png_image_from_file(file_name : String, *, lazy : Bool = false) : Image
      if lazy
        Image.new(LibHaru.load_png_image_from_file2(self, file_name), self)
      else
        Image.new(LibHaru.load_png_image_from_file(self, file_name), self)
      end
    end

    # loads a PNG image from a file path or a `Bytes` buffer.
    #
    # * *source* a file path (`String` or `Path`) or raw PNG data (`Bytes`).
    # * *lazy* (file only) if `true`, defers loading the pixel data until the PDF
    #   is written, which reduces peak memory usage for large images.
    def load_png_image(source : String | Path, lazy : Bool = false) : Image
      if lazy
        Image.new(LibHaru.load_png_image_from_file2(self, source.to_s), self)
      else
        Image.new(LibHaru.load_png_image_from_file(self, source.to_s), self)
      end
    end

    # :ditto:
    def load_png_image(source : Bytes) : Image
      Image.new(LibHaru.load_png_image_from_mem(self, source.to_unsafe, uint(source.size)), self)
    end

    # loads an image which has "raw" image format.
    # This function loads the data without any conversion.
    # So it is usually faster than the other functions.
    #
    # `load_raw_image_from_file` can load 3 types of format described below.
    #
    # * *file_name* path to a RAW image file.
    # * *width* the width of the image file.
    # * *height* the height of the image file.
    # * *color_space* `ColorSpace::DeviceGray` or `ColorSpace::DeviceRgb`
    #   or `ColorSpace::DeviceCmyk` is allowed.
    #
    # ### `ColorSpace::DeviceGray`
    #
    # The gray scale describes one pixel by one byte. And the size of the
    # image data is same as `width * height`.
    # The sequence of the data is as follows.
    #
    # <table style="width: 100px; text-align: left;" cellspacing="1" cellpadding="1" border="1">
    #   <tbody>
    #   <tr>
    #     <td style="vertical-align: top; background-color: rgb(204, 204, 204); text-align: center;">1<br>
    #     </td>
    #     <td style="vertical-align: top; background-color: rgb(204, 204, 204); text-align: center;">2<br>
    #     </td>
    #     <td style="vertical-align: top; background-color: rgb(204, 204, 204); text-align: center;">3<br>
    #     </td>
    #     <td style="vertical-align: top; background-color: rgb(204, 204, 204); text-align: center;">4<br>
    #     </td>
    #   </tr>
    #   <tr>
    #     <td style="vertical-align: top; background-color: rgb(204, 204, 204); text-align: center;">6<br>
    #     </td>
    #     <td style="vertical-align: top; background-color: rgb(204, 204, 204); text-align: center;">7<br>
    #     </td>
    #     <td style="vertical-align: top; background-color: rgb(204, 204, 204); text-align: center;">8<br>
    #     </td>
    #     <td style="vertical-align: top; background-color: rgb(204, 204, 204); text-align: center;">9<br>
    #     </td>
    #   </tr>
    #   <tr>
    #     <td style="vertical-align: top; background-color: rgb(204, 204, 204); text-align: center;">11<br>
    #     </td>
    #     <td style="vertical-align: top; background-color: rgb(204, 204, 204); text-align: center;">12<br>
    #     </td>
    #     <td style="vertical-align: top; background-color: rgb(204, 204, 204); text-align: center;">13<br>
    #     </td>
    #     <td style="vertical-align: top; background-color: rgb(204, 204, 204); text-align: center;">14<br>
    #     </td>
    #   </tr>
    # </tbody>
    # </table>
    #
    # ### `ColorSpace::DeviceRgb`
    #
    # The 24bit RGB color image describes one pixel by 3 byte (each one byte
    # describes a value of either red, green or blue). And the size of the
    # image is same as `width * height * 3`.
    # The sequence of the data is as follows.
    #
    # <table style="width: 100px; text-align: left;" cellspacing="1" cellpadding="1" border="1">
    #   <tbody>
    #     <tr>
    #       <td style="vertical-align: top; background-color: rgb(255, 204, 204); text-align: center;">1<br>
    #       </td>
    #       <td style="vertical-align: top; background-color: rgb(153, 255, 153); text-align: center;">1<br>
    #       </td>
    #       <td style="vertical-align: top; background-color: rgb(204, 255, 255); text-align: center;">1<br>
    #       </td>
    #       <td style="vertical-align: top; background-color: rgb(255, 204, 204); text-align: center;">2<br>
    #       </td>
    #       <td style="vertical-align: top; background-color: rgb(153, 255, 153); text-align: center;">2<br>
    #       </td>
    #       <td style="vertical-align: top; background-color: rgb(204, 255, 255); text-align: center;">2<br>
    #       </td>
    #       <td style="vertical-align: top; background-color: rgb(255, 204, 204); text-align: center;">3<br>
    #       </td>
    #       <td style="vertical-align: top; background-color: rgb(153, 255, 153); text-align: center;">3<br>
    #       </td>
    #       <td style="vertical-align: top; background-color: rgb(204, 255, 255); text-align: center;">3<br>
    #       </td>
    #       <td style="vertical-align: top; background-color: rgb(255, 204, 204); text-align: center;">4<br>
    #       </td>
    #       <td style="vertical-align: top; background-color: rgb(153, 255, 153); text-align: center;">4<br>
    #       </td>
    #       <td style="vertical-align: top; text-align: center; background-color: rgb(204, 255, 255);">4<br>
    #       </td>
    #     </tr>
    #     <tr>
    #       <td style="vertical-align: top; background-color: rgb(255, 204, 204); text-align: center;">6<br>
    #       </td>
    #       <td style="vertical-align: top; background-color: rgb(153, 255, 153); text-align: center;">6<br>
    #       </td>
    #       <td style="vertical-align: top; background-color: rgb(204, 255, 255); text-align: center;">6<br>
    #       </td>
    #       <td style="vertical-align: top; background-color: rgb(255, 204, 204); text-align: center;">7<br>
    #       </td>
    #       <td style="vertical-align: top; background-color: rgb(153, 255, 153); text-align: center;">7<br>
    #       </td>
    #       <td style="vertical-align: top; background-color: rgb(204, 255, 255); text-align: center;">7<br>
    #       </td>
    #       <td style="vertical-align: top; background-color: rgb(255, 204, 204); text-align: center;">8<br>
    #       </td>
    #       <td style="vertical-align: top; background-color: rgb(153, 255, 153); text-align: center;">8<br>
    #       </td>
    #       <td style="vertical-align: top; background-color: rgb(204, 255, 255); text-align: center;">8<br>
    #       </td>
    #       <td style="vertical-align: top; background-color: rgb(255, 204, 204); text-align: center;">9<br>
    #       </td>
    #       <td style="vertical-align: top; background-color: rgb(153, 255, 153); text-align: center;">9<br>
    #       </td>
    #       <td style="vertical-align: top; text-align: center; background-color: rgb(204, 255, 255);">9<br>
    #       </td>
    #     </tr>
    #     <tr>
    #       <td style="vertical-align: top; background-color: rgb(255, 204, 204); text-align: center;">11<br>
    #       </td>
    #       <td style="vertical-align: top; background-color: rgb(153, 255, 153); text-align: center;">11<br>
    #       </td>
    #       <td style="vertical-align: top; background-color: rgb(204, 255, 255); text-align: center;">11<br>
    #       </td>
    #       <td style="vertical-align: top; background-color: rgb(255, 204, 204); text-align: center;">12<br>
    #       </td>
    #       <td style="vertical-align: top; background-color: rgb(153, 255, 153); text-align: center;">12<br>
    #       </td>
    #       <td style="vertical-align: top; background-color: rgb(204, 255, 255); text-align: center;">12<br>
    #       </td>
    #       <td style="vertical-align: top; background-color: rgb(255, 204, 204); text-align: center;">13<br>
    #       </td>
    #       <td style="vertical-align: top; background-color: rgb(153, 255, 153); text-align: center;">13<br>
    #       </td>
    #       <td style="vertical-align: top; background-color: rgb(204, 255, 255); text-align: center;">13<br>
    #       </td>
    #       <td style="vertical-align: top; background-color: rgb(255, 204, 204); text-align: center;">14<br>
    #       </td>
    #       <td style="vertical-align: top; background-color: rgb(153, 255, 153); text-align: center;">14<br>
    #       </td>
    #       <td style="vertical-align: top; text-align: center; background-color: rgb(204, 255, 255);">14<br>
    #       </td>
    #     </tr>
    #   </tbody>
    # </table>
    #
    # ### `ColorSpace::DeviceCmyk`
    #
    # The 36bit CMYK color image describes one pixel by 4 byte (each one
    # byte describes a value of either Cyan Magenta Yellow Black).
    # And the size of the image is same as `width * height * 4`.
    # The sequence of the data is as follows.
    #
    # <table style="width: 100px; text-align: left;" cellspacing="1" cellpadding="1" border="1">
    #   <tbody>
    #     <tr>
    #       <td style="vertical-align: top; text-align: center; background-color: rgb(204, 255, 255);">1<br>
    #       </td>
    #       <td style="vertical-align: top; text-align: center; background-color: rgb(255, 204, 255);">1<br>
    #       </td>
    #       <td style="vertical-align: top; text-align: center; background-color: rgb(255, 255, 153);">1<br>
    #       </td>
    #       <td style="vertical-align: top; text-align: center; background-color: rgb(204, 204, 204);">1<br>
    #       </td>
    #       <td style="vertical-align: top; text-align: center; background-color: rgb(204, 255, 255);">2<br>
    #       </td>
    #       <td style="vertical-align: top; text-align: center; background-color: rgb(255, 204, 255);">2<br>
    #       </td>
    #       <td style="vertical-align: top; text-align: center; background-color: rgb(255, 255, 153);">2<br>
    #       </td>
    #       <td style="vertical-align: top; text-align: center; background-color: rgb(204, 204, 204);">2<br>
    #       </td>
    #       <td style="vertical-align: top; text-align: center; background-color: rgb(204, 255, 255);">3<br>
    #       </td>
    #       <td style="vertical-align: top; text-align: center; background-color: rgb(255, 204, 255);">3<br>
    #       </td>
    #       <td style="vertical-align: top; text-align: center; background-color: rgb(255, 255, 153);">3<br>
    #       </td>
    #       <td style="vertical-align: top; text-align: center; background-color: rgb(204, 204, 204);">3<br>
    #       </td>
    #       <td style="vertical-align: top; text-align: center; background-color: rgb(204, 255, 255);">4<br>
    #       </td>
    #       <td style="vertical-align: top; text-align: center; background-color: rgb(255, 204, 255);">4<br>
    #       </td>
    #       <td style="vertical-align: top; text-align: center; background-color: rgb(255, 255, 153);">4<br>
    #       </td>
    #       <td style="vertical-align: top; text-align: center; background-color: rgb(204, 204, 204);">4<br>
    #       </td>
    #     </tr>
    #     <tr>
    #       <td style="vertical-align: top; text-align: center; background-color: rgb(204, 255, 255);">6<br>
    #       </td>
    #       <td style="vertical-align: top; text-align: center; background-color: rgb(255, 204, 255);">6<br>
    #       </td>
    #       <td style="vertical-align: top; text-align: center; background-color: rgb(255, 255, 153);">6<br>
    #       </td>
    #       <td style="vertical-align: top; text-align: center; background-color: rgb(204, 204, 204);">6<br>
    #       </td>
    #       <td style="vertical-align: top; text-align: center; background-color: rgb(204, 255, 255);">7<br>
    #       </td>
    #       <td style="vertical-align: top; text-align: center; background-color: rgb(255, 204, 255);">7<br>
    #       </td>
    #       <td style="vertical-align: top; text-align: center; background-color: rgb(255, 255, 153);">7<br>
    #       </td>
    #       <td style="vertical-align: top; text-align: center; background-color: rgb(204, 204, 204);">7<br>
    #       </td>
    #       <td style="vertical-align: top; text-align: center; background-color: rgb(204, 255, 255);">8<br>
    #       </td>
    #       <td style="vertical-align: top; text-align: center; background-color: rgb(255, 204, 255);">8<br>
    #       </td>
    #       <td style="vertical-align: top; text-align: center; background-color: rgb(255, 255, 153);">8<br>
    #       </td>
    #       <td style="vertical-align: top; text-align: center; background-color: rgb(204, 204, 204);">8<br>
    #       </td>
    #       <td style="vertical-align: top; text-align: center; background-color: rgb(204, 255, 255);">9<br>
    #       </td>
    #       <td style="vertical-align: top; text-align: center; background-color: rgb(255, 204, 255);">9<br>
    #       </td>
    #       <td style="vertical-align: top; text-align: center; background-color: rgb(255, 255, 153);">9<br>
    #       </td>
    #       <td style="vertical-align: top; text-align: center; background-color: rgb(204, 204, 204);">9<br>
    #       </td>
    #     </tr>
    #     <tr>
    #       <td style="vertical-align: top; text-align: center; background-color: rgb(204, 255, 255);">11<br>
    #       </td>
    #       <td style="vertical-align: top; text-align: center; background-color: rgb(255, 204, 255);">11<br>
    #       </td>
    #       <td style="vertical-align: top; text-align: center; background-color: rgb(255, 255, 153);">11<br>
    #       </td>
    #       <td style="vertical-align: top; text-align: center; background-color: rgb(204, 204, 204);">11<br>
    #       </td>
    #       <td style="vertical-align: top; text-align: center; background-color: rgb(204, 255, 255);">12<br>
    #       </td>
    #       <td style="vertical-align: top; text-align: center; background-color: rgb(255, 204, 255);">12<br>
    #       </td>
    #       <td style="vertical-align: top; text-align: center; background-color: rgb(255, 255, 153);">12<br>
    #       </td>
    #       <td style="vertical-align: top; text-align: center; background-color: rgb(204, 204, 204);">12<br>
    #       </td>
    #       <td style="vertical-align: top; text-align: center; background-color: rgb(204, 255, 255);">13<br>
    #       </td>
    #       <td style="vertical-align: top; text-align: center; background-color: rgb(255, 204, 255);">13<br>
    #       </td>
    #       <td style="vertical-align: top; text-align: center; background-color: rgb(255, 255, 153);">13<br>
    #       </td>
    #       <td style="vertical-align: top; text-align: center; background-color: rgb(204, 204, 204);">13<br>
    #       </td>
    #       <td style="vertical-align: top; text-align: center; background-color: rgb(204, 255, 255);">14<br>
    #       </td>
    #       <td style="vertical-align: top; text-align: center; background-color: rgb(255, 204, 255);">14<br>
    #       </td>
    #       <td style="vertical-align: top; text-align: center; background-color: rgb(255, 255, 153);">14<br>
    #       </td>
    #       <td style="vertical-align: top; text-align: center; background-color: rgb(204, 204, 204);">14<br>
    #       </td>
    #     </tr>
    #   </tbody>
    # </table>
    def load_raw_image_from_file(file_name : String, width : Number,
                                 height : Number, color_space : ColorSpace) : Image
      Image.new(LibHaru.load_raw_image_from_file(self, file_name, uint(width), uint(height), color_space), self)
    end

    # loads an image which has "raw" image format from buffer.
    # This function loads the data without any conversion. So it is
    # usually faster than the other functions.
    #
    # The formats that `load_raw_image_from_mem` can load is the same as `load_raw_image_from_file`.
    #
    # * *buf* buffer with a raw memory image, has to implement `#unsafe`.
    # * *width* the width of the image.
    # * *height* the height of the image.
    # * *color_space* `ColorSpace::DeviceGray` or `ColorSpace::DeviceRgb`
    #   or `ColorSpace::DeviceCmyk` is allowed.
    # * *bits_per_component* The bit size of each color component. The valid value is either 1, 2, 4, 8.
    def load_raw_image_from_mem(buf, width : Number, height : Number,
                                color_space : ColorSpace = ColorSpace::DeviceRgb,
                                bits_per_component : UInt8 = 8)
      if buf.responds_to?(:size)
        # the number of bytes libharu reads
        required = if color_space.device_gray? && bits_per_component == 1
                     (width.to_u64 + 7) // 8 * height.to_u64
                   else
                     components = {ColorSpace::DeviceRgb => 3, ColorSpace::DeviceCmyk => 4}[color_space]? || 1
                     (width.to_u64 * height.to_u64 * bits_per_component + 7) // 8 * components
                   end
        check_buffer buf.size, required
      end
      Image.new(LibHaru.load_raw_image_from_mem(self, buf, uint(width), uint(height), color_space, uint(bits_per_component)), self)
    end

    # loads an image which has "raw" image format from buffer.
    # This function loads the data without any conversion. So it is
    # usually faster than the other functions.
    def load_raw_image_from_mem(img : Raw::Image)
      load_raw_image_from_mem(img, img.width, img.height, img.color_space, 8)
    end

    # loads an external Jpeg image file.
    #
    # * *file_name* path to a jpeg image file.
    def load_jpeg_image_from_file(file_name : String)
      Image.new(LibHaru.load_jpeg_image_from_file(self, file_name), self)
    end

    # loads a JPEG image from a file path or a `Bytes` buffer.
    #
    # * *source* a file path (`String` or `Path`) or raw JPEG data (`Bytes`).
    def load_jpeg_image(source : String | Path) : Image
      Image.new(LibHaru.load_jpeg_image_from_file(self, source.to_s), self)
    end

    # :ditto:
    def load_jpeg_image(source : Bytes) : Image
      Image.new(LibHaru.load_jpeg_image_from_mem(self, source.to_unsafe, uint(source.size)), self)
    end

    # loads a 1-bit bilevel image from a `Bytes` buffer.
    # Each row occupies *line_width* bytes; individual pixels are packed MSB-first.
    #
    # * *source* raw image data.
    # * *width* image width in pixels.
    # * *height* image height in pixels.
    # * *line_width* byte width of one scanline (must be ≥ ⌈*width*/8⌉).
    # * *black_is1* if `true`, a set bit is black; if `false`, a set bit is white.
    # * *top_is_first* if `true`, the first byte row is the top of the image.
    def load_raw1_bit_image(source : Bytes, *, width : Number, height : Number,
                            line_width : Number, black_is1 : Bool = true,
                            top_is_first : Bool = true) : Image
      check_buffer source.size, {line_width.to_u64, (width.to_u64 + 7) // 8}.max * height.to_u64
      Image.new(LibHaru.image_load_raw1_bit_image_from_mem(
        self, source.to_unsafe, uint(width), uint(height), uint(line_width),
        bool(black_is1), bool(top_is_first)
      ), self)
    end

    # creates a new extended graphics state object. Use it to set transparency
    # and blend modes on a page via `Page#ext_g_state=`.
    def create_ext_g_state : ExtGState
      ExtGState.new(LibHaru.create_ext_g_state(self), self)
    end

    # creates a new shading object.
    #
    # * *type* the type of shading (see `ShadingType`)
    # * *color_space* the color space of the shading (see `ColorSpace`)
    # * *x_min*, *x_max*, *y_min*, *y_max* the bounding box of the shading
    def create_shading(type : ShadingType, color_space : ColorSpace,
                       x_min : Number, x_max : Number,
                       y_min : Number, y_max : Number) : Shading
      Shading.new(LibHaru.shading_new(self, type.to_u32, color_space.to_u32,
        real(x_min), real(x_max), real(y_min), real(y_max)), self)
    end

    def creation_date : Time?
      v = LibHaru.get_info_attr(self, InfoType::CreationDate)
      Date.parse(String.new(v)) unless v.null?
    end

    def creation_date=(time : Time)
      LibHaru.set_info_date_attr(self, InfoType::CreationDate, Date.new(time))
    end

    def mod_date : Time?
      v = LibHaru.get_info_attr(self, InfoType::ModDate)
      Date.parse(String.new(v)) unless v.null?
    end

    def mod_date=(time : Time)
      LibHaru.set_info_date_attr(self, InfoType::ModDate, Date.new(time))
    end

    def author : String?
      nilable_str LibHaru.get_info_attr(self, InfoType::Author)
    end

    def author=(v : String)
      LibHaru.set_info_attr(self, InfoType::Author, v)
    end

    def creator : String?
      nilable_str LibHaru.get_info_attr(self, InfoType::Producer)
    end

    def creator=(v : String)
      LibHaru.set_info_attr(self, InfoType::Producer, v)
    end

    def title : String?
      nilable_str LibHaru.get_info_attr(self, InfoType::Title)
    end

    def title=(v : String)
      LibHaru.set_info_attr(self, InfoType::Title, v)
    end

    def subject : String?
      nilable_str LibHaru.get_info_attr(self, InfoType::Subject)
    end

    def subject=(v : String)
      LibHaru.set_info_attr(self, InfoType::Subject, v)
    end

    def keywords : String?
      nilable_str LibHaru.get_info_attr(self, InfoType::Keywords)
    end

    def keywords=(v : String)
      LibHaru.set_info_attr(self, InfoType::Keywords, v)
    end

    # sets the pasword for the document.
    # If the password is set, contents in the document are encrypted.
    #
    # * *owner_password* the password for the owner of the document.
    #   The owner can change the permission of the document.
    #   `nil`, zero length string and the same value as user password
    #   are not allowed.
    # * *user_password* the password for the user of the document.
    # The user_password is allowed to be set to `nil` or zero length string.
    # * *permission* the flags specifying which operations are permitted.
    #   This parameter is set by logical addition of the following values.
    def set_password_and_permission(owner_password : String, *,
                                    user_password : String? = nil,
                                    permission : Permission = Permission::EnableRead,
                                    encryption_mode : EncryptMode = EncryptMode::EncryptR3,
                                    encryption_key_len_bytes : Int32 = 16)
      LibHaru.set_password(self, owner_password, user_password)
      LibHaru.set_permission(self, permission)
      LibHaru.set_encryption_mode(self, encryption_mode, uint(encryption_key_len_bytes))
    end

    # set the mode of compression.
    def compression_mode=(mode : CompressionMode)
      LibHaru.set_compression_mode(self, mode)
    end

    # ## Helper ###

    # custom pages are subclasses of `Page` that can have more methods
    # for higher level page constructs.
    #
    # ```
    # class MyPage < Hpdf::Page
    #   # ...
    # end
    #
    # pdf = Hpdf::Doc.new do |pdf|
    # page = pdf.add_custom_page(MyPage)
    # # ...
    # ```
    def add_custom_page(klass)
      page = klass.new(LibHaru.add_page(self), self)
      @pages << page
      page
    end

    # ## PDF/A and embedded files ###

    # Sets the PDF/A conformance level and generates the required XMP metadata block.
    # Must be called before adding pages.
    #
    # * *level* the conformance level (see `PDFAConformance`).
    def pdfa_conformance=(level : PDFAConformance)
      LibHaru.set_pdfa_conformance(self, LibHaru::PDFAType.new(level.value))
      LibHaru.pdfa_add_xmp_metadata(self)
      LibHaru.pdfa_generate_id(self)
    end

    # Injects a raw XMP namespace extension block into the document XMP stream.
    #
    # * *xml* a well-formed XML string declaring additional XMP namespaces
    #   and schema descriptions, appended verbatim to the document's XMP packet.
    def add_xmp_extension(xml : String)
      LibHaru.pdfa_add_xmp_extension(self, xml)
    end

    # Loads an ICC color profile from *path* and returns an output-intent handle.
    #
    # * *path* path to the ICC profile file on disk.
    # * *num_component* number of color components: 1 (gray), 3 (RGB), or 4 (CMYK).
    #
    # Pass the returned handle to `append_output_intents`.
    def load_icc_profile(path : String, num_component : Int32 = 3) : LibHaru::OutputIntent
      LibHaru.load_icc_profile_from_file(self, path, num_component)
    end

    # Appends a PDF/A `/OutputIntents` entry using an ICC color profile.
    #
    # Required by PDF/A-1b and later for colour-space definition.
    # * *name* the colour-space name that appears in the output intent (e.g. `"sRGB"`).
    # * *profile* a handle returned by `load_icc_profile`.
    def append_output_intents(name : String, profile : LibHaru::OutputIntent) : Nil
      LibHaru.append_output_intents(self, name, profile)
    end

    # Attaches a file from *path* on disk and configures its embedded-file metadata.
    # The file must exist on disk until `save_to_file` or `to_io` is called.
    # Returns `self` to allow chaining.
    #
    # * *path* path to the file on disk to embed.
    # * *name* display name for the attachment (defaults to the file's basename).
    # * *description* optional human-readable description of the attachment.
    # * *subtype* MIME type of the attached file (default: `"text/xml"`).
    # * *relationship* how the attachment relates to the document (see `AFRelationship`).
    # * *size* optional file size in bytes stored in the attachment metadata.
    # * *creation_date* optional creation timestamp stored in the attachment metadata.
    # * *modification_date* optional last-modification timestamp stored in the attachment metadata.
    def attach_file(path : String, *,
                    name : String = File.basename(path),
                    description : String? = nil,
                    subtype : String = "text/xml",
                    relationship : AFRelationship = AFRelationship::Alternative,
                    size : UInt64? = nil,
                    creation_date : Time? = nil,
                    modification_date : Time? = nil) : self
      ef = LibHaru.attach_file(self, path)
      raise_error unless ef # libharu does not call the error handler here
      LibHaru.embedded_file_set_name(ef, name)
      LibHaru.embedded_file_set_subtype(ef, subtype)
      LibHaru.embedded_file_set_af_relationship(ef, LibHaru::AFRelationship.new(relationship.value.to_u32))
      LibHaru.embedded_file_set_description(ef, description) if description
      LibHaru.embedded_file_set_size(ef, size) if size
      LibHaru.embedded_file_set_creation_date(ef, Date.new(creation_date).to_unsafe) if creation_date
      LibHaru.embedded_file_set_last_modification_date(ef, Date.new(modification_date).to_unsafe) if modification_date
      self
    end

    # ## DSL ###

    # build enables DSL style access to building a doc
    def self.build(&)
      doc = new
      with doc yield doc
      doc
    end

    # build enables DSL style access to building a doc
    def build(&)
      with self yield self
    end

    # page enables DSL style usage of the document. It calls `#add_page`
    # and then executes the passed block in the context of the page.
    #
    # * *klass* can be changed to a subclass of `Page` in order
    #   to create methods for higher level page constructs.
    #
    # ### Example with custom page class
    # ```
    # class MyPage < Hpdf::Page
    #   # ...
    # end
    #
    # Hpdf::Doc.build do |pdf|
    #   page(MyPage) do |page|
    #     # ...
    #   end
    # end
    # ```
    def page(klass = Page, &)
      page = add_custom_page(klass)
      with page yield page
    end

    # libharu reads *required* bytes without knowing the size of the buffer
    private def check_buffer(size, required)
      return if size >= required
      raise ArgumentError.new("the buffer has #{size} bytes, but the image needs #{required}")
    end

    # raises the error that is recorded in the document
    private def raise_error
      error_no = LibHaru.get_error(self)
      detail_no = LibHaru.get_error_detail(self)
      LibHaru.reset_error(self)
      raise Hpdf.errcode(error_no, detail_no)
    end
  end
end
