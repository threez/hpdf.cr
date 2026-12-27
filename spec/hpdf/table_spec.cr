describe Hpdf::Table do
  it "can create a table" do
    testdoc "table" do
      page do
        sudoku = [
          [9, 0, 4, 0, 8, 0, 0, 0, 0],
          [0, 0, 0, 7, 0, 0, 0, 9, 0],
          [2, 8, 0, 0, 0, 0, 4, 0, 1],
          [0, 0, 0, 5, 1, 0, 0, 4, 6],
          [0, 2, 0, 0, 4, 0, 0, 0, 0],
          [0, 0, 5, 8, 0, 0, 9, 0, 7],
          [4, 0, 6, 0, 5, 8, 7, 1, 3],
          [5, 7, 2, 0, 3, 9, 0, 8, 4],
          [0, 1, 0, 0, 7, 6, 0, 0, 0],
        ]

        text Hpdf::Base14::Helvetica, 20 do
          move_text_pos 100, 450
          show_text "Sudoku"
        end

        table(x: 100, y: 100, width: 300, height: 300) do
          sudoku.each do |row_data|
            row do
              row_data.each do |val|
                cell do |page, rect|
                  if val != 0
                    # gray background for prefilled numbers
                    page.context do
                      page.gray_fill = 0.9
                      rectangle rect
                      fill
                    end

                    page.text Hpdf::Base14::Helvetica, 16 do
                      # center text
                      rect.x += 12
                      rect.y -= 7

                      # draw text
                      text_rect rect, val.to_s
                    end
                  end
                end
              end
            end
          end
        end

        text Hpdf::Base14::Helvetica, 20 do
          move_text_pos 100, 650
          show_text "Cell span and spacing"
        end

        table(x: 100, y: 500, width: 300, height: 120,
          line_width: 1, spacing: 2) do
          row do
            cell span: 2 { }
            cell span: 4 { }
          end
          row do
            cell { }
            cell { }
            cell { }
            cell { }
            cell { }
            cell { }
          end
          row do
            cell span: 2 { }
            cell span: 3 { }
            cell span: 1 { }
          end
          row do
            cell span: 5 { }
            cell span: 1 { }
          end
          row do
            cell span: 3 { }
            cell span: 3 { }
          end
          row do
            cell span: 2 { }
            cell span: 2 { }
            cell span: 2 { }
          end
          row do
            cell { }
            cell { }
            cell { }
            cell { }
            cell { }
            cell { }
          end
          row do
            cell span: 6 { }
          end
        end
      end
    end
  end

  it "separates cells by the line width and the spacing in both directions" do
    rects = [] of Hpdf::Rectangle
    testpage do |page|
      page.line_width = 20
      table(x: 100, y: 100, width: 300, height: 300, line_width: 1, spacing: 2) do
        3.times do
          row do
            2.times { cell { |_, rect| rects << rect } }
          end
        end
      end
    end

    # columns
    (rects[1].left - rects[0].right).should be_close(3, 0.01)
    rects[0].left.should be_close(100, 0.01)
    rects[1].right.should be_close(400, 0.01)

    # rows
    rects[0].top.should be_close(400, 0.01)
    (rects[0].bottom - rects[2].top).should be_close(3, 0.01)
    (rects[2].bottom - rects[4].top).should be_close(3, 0.01)
    rects[4].bottom.should be_close(100, 0.01)
  end
end
