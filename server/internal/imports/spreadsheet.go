package imports

import (
	"archive/zip"
	"bytes"
	"encoding/xml"
	"fmt"
	"io"
	"sort"
	"strconv"
	"strings"
)

// sheet is the parsed table shared by CSV and XLSX imports. Row numbers are
// 1-based file rows so row errors point at the original sheet row.
type sheet struct {
	header      []string
	rows        []sourceRow
	mergedCells int
}

type sourceRow struct {
	number int
	cells  []string
}

type xlsxSharedStrings struct {
	Items []xlsxStringItem `xml:"si"`
}

type xlsxStringItem struct {
	Text string `xml:"t"`
	Runs []struct {
		Text string `xml:"t"`
	} `xml:"r"`
}

type xlsxWorksheet struct {
	Rows []struct {
		Number int `xml:"r,attr"`
		Cells  []struct {
			Ref    string `xml:"r,attr"`
			Type   string `xml:"t,attr"`
			Value  string `xml:"v"`
			Inline string `xml:"is>t"`
			Runs   []struct {
				Text string `xml:"t"`
			} `xml:"is>r"`
		} `xml:"c"`
	} `xml:"sheetData>row"`
	Merges []struct {
		Ref string `xml:"ref,attr"`
	} `xml:"mergeCells>mergeCell"`
}

const (
	maxSpreadsheetBytes = 32 << 20
	maxSpreadsheetRows  = 50000
	maxSpreadsheetCols  = 256
	maxSpreadsheetCells = 2000000
)

func readZipFile(f *zip.File, max int64) ([]byte, error) {
	rc, err := f.Open()
	if err != nil {
		return nil, err
	}
	defer rc.Close()
	return io.ReadAll(io.LimitReader(rc, max+1))
}

func parseXLSX(data []byte) (sheet, error) {
	if len(data) == 0 {
		return sheet{}, fmt.Errorf("%w: the spreadsheet is empty", ErrFile)
	}
	reader, err := zip.NewReader(bytes.NewReader(data), int64(len(data)))
	if err != nil {
		return sheet{}, fmt.Errorf("%w: invalid XLSX file", ErrFile)
	}
	files := make(map[string]*zip.File, len(reader.File))
	sheetNames := []string{}
	for _, f := range reader.File {
		files[f.Name] = f
		if strings.HasPrefix(f.Name, "xl/worksheets/") && strings.HasSuffix(f.Name, ".xml") {
			sheetNames = append(sheetNames, f.Name)
		}
	}
	if len(sheetNames) == 0 {
		return sheet{}, fmt.Errorf("%w: the spreadsheet has no worksheet", ErrFile)
	}
	sortSheetNames(sheetNames)

	shared := []string{}
	if f := files["xl/sharedStrings.xml"]; f != nil {
		raw, err := readZipFile(f, maxSpreadsheetBytes)
		if err != nil {
			return sheet{}, fmt.Errorf("%w: cannot read shared strings", ErrFile)
		}
		var sst xlsxSharedStrings
		if err := xml.Unmarshal(raw, &sst); err != nil {
			return sheet{}, fmt.Errorf("%w: shared strings are not valid XML", ErrFile)
		}
		for _, item := range sst.Items {
			var b strings.Builder
			b.WriteString(item.Text)
			for _, run := range item.Runs {
				b.WriteString(run.Text)
			}
			shared = append(shared, b.String())
		}
	}

	raw, err := readZipFile(files[sheetNames[0]], maxSpreadsheetBytes)
	if err != nil {
		return sheet{}, fmt.Errorf("%w: cannot read worksheet", ErrFile)
	}
	var ws xlsxWorksheet
	if err := xml.Unmarshal(raw, &ws); err != nil {
		return sheet{}, fmt.Errorf("%w: worksheet is not valid XML", ErrFile)
	}
	if len(ws.Merges) > 2000 {
		return sheet{}, fmt.Errorf("%w: too many merged cells", ErrFile)
	}

	grid := map[int]map[int]string{}
	maxRow := 0
	maxCol := 0
	cellCount := 0
	for _, row := range ws.Rows {
		rowNumber := row.Number
		if rowNumber < 1 {
			rowNumber = maxRow + 1
		}
		if rowNumber > maxSpreadsheetRows {
			return sheet{}, fmt.Errorf("%w: the spreadsheet has more than %d rows", ErrFile, maxSpreadsheetRows)
		}
		if rowNumber > maxRow {
			maxRow = rowNumber
		}
		cells := grid[rowNumber]
		if cells == nil {
			cells = map[int]string{}
			grid[rowNumber] = cells
		}
		nextCol := 0
		for _, cell := range row.Cells {
			col := nextCol
			if cell.Ref != "" {
				if parsed, ok := columnIndex(cell.Ref); ok {
					col = parsed
				}
			}
			if col < 0 || col >= maxSpreadsheetCols {
				return sheet{}, fmt.Errorf("%w: the spreadsheet has more than %d columns", ErrFile, maxSpreadsheetCols)
			}
			cellCount++
			if cellCount > maxSpreadsheetCells {
				return sheet{}, fmt.Errorf("%w: the spreadsheet has too many cells", ErrFile)
			}
			nextCol = col + 1
			if col+1 > maxCol {
				maxCol = col + 1
			}
			cells[col] = cellText(cell.Type, cell.Value, cell.Inline, cell.Runs, shared)
		}
	}
	if maxRow == 0 {
		return sheet{}, fmt.Errorf("%w: the spreadsheet is empty", ErrFile)
	}

	type rect struct{ r1, c1, r2, c2 int }
	merges := make([]rect, 0, len(ws.Merges))
	for _, item := range ws.Merges {
		if r, ok := parseRange(item.Ref); ok {
			if r[2] > maxSpreadsheetRows || r[3] >= maxSpreadsheetCols {
				return sheet{}, fmt.Errorf("%w: the merged cell range is too large", ErrFile)
			}
			merges = append(merges, rect{r[0], r[1], r[2], r[3]})
		}
	}
	// Fill merged ranges from the top-left cell so vertically merged values
	// (for example a shared academic year) reach every covered data row.
	for _, m := range merges {
		value := grid[m.r1][m.c1]
		for row := m.r1; row <= m.r2; row++ {
			cells := grid[row]
			if cells == nil {
				cells = map[int]string{}
				grid[row] = cells
			}
			for col := m.c1; col <= m.c2; col++ {
				if strings.TrimSpace(cells[col]) == "" {
					cells[col] = value
				}
			}
		}
	}

	headerRow := 0
	bannerRows := map[int]bool{}
	for _, m := range merges {
		if m.c2 > m.c1 {
			for row := m.r1; row <= m.r2; row++ {
				bannerRows[row] = true
			}
		}
	}
	for row := 1; row <= maxRow; row++ {
		distinct := map[string]bool{}
		for col := 0; col < maxCol; col++ {
			value := strings.TrimSpace(grid[row][col])
			if value != "" {
				distinct[value] = true
			}
		}
		if len(distinct) == 0 {
			continue
		}
		// Skip a merged title banner such as "Student list" above the header.
		if len(distinct) == 1 && bannerRows[row] && row < maxRow {
			continue
		}
		headerRow = row
		break
	}
	if headerRow == 0 {
		return sheet{}, fmt.Errorf("%w: the spreadsheet has no header row", ErrFile)
	}

	header := make([]string, maxCol)
	for col := 0; col < maxCol; col++ {
		header[col] = strings.TrimSpace(grid[headerRow][col])
	}
	header = uniqueHeaders(header)
	rows := make([]sourceRow, 0, maxRow-headerRow)
	for row := headerRow + 1; row <= maxRow; row++ {
		cells := make([]string, maxCol)
		empty := true
		for col := 0; col < maxCol; col++ {
			value := strings.TrimSpace(grid[row][col])
			cells[col] = value
			if value != "" {
				empty = false
			}
		}
		if empty {
			continue
		}
		rows = append(rows, sourceRow{number: row, cells: cells})
	}
	return sheet{header: header, rows: rows, mergedCells: len(merges)}, nil
}

// sortSheetNames orders worksheet part names naturally, so sheet2 comes before
// sheet10 when a workbook has ten or more sheets.
func sortSheetNames(names []string) {
	sort.Slice(names, func(i, j int) bool {
		ai, an := sheetNumber(names[i])
		bj, bn := sheetNumber(names[j])
		if ai != bj {
			return ai < bj
		}
		return an < bn
	})
}

func sheetNumber(name string) (int, string) {
	base := strings.TrimSuffix(name, ".xml")
	cut := len(base)
	for cut > 0 && base[cut-1] >= '0' && base[cut-1] <= '9' {
		cut--
	}
	number, err := strconv.Atoi(base[cut:])
	if err != nil {
		return 0, base
	}
	return number, base[:cut]
}

func cellText(kind, value, inline string, runs []struct {
	Text string `xml:"t"`
}, shared []string) string {
	switch kind {
	case "s":
		index, err := strconv.Atoi(strings.TrimSpace(value))
		if err == nil && index >= 0 && index < len(shared) {
			return shared[index]
		}
		return ""
	case "inlineStr":
		var b strings.Builder
		b.WriteString(inline)
		for _, run := range runs {
			b.WriteString(run.Text)
		}
		return b.String()
	case "b":
		if strings.TrimSpace(value) == "1" {
			return "true"
		}
		return "false"
	default:
		return cleanNumber(value)
	}
}

func cleanNumber(value string) string {
	text := strings.TrimSpace(value)
	if text == "" || !strings.Contains(text, ".") {
		return text
	}
	number, err := strconv.ParseFloat(text, 64)
	if err != nil {
		return text
	}
	if number == float64(int64(number)) && number >= -1e15 && number <= 1e15 {
		return strconv.FormatInt(int64(number), 10)
	}
	return text
}

func columnIndex(ref string) (int, bool) {
	col := 0
	letters := 0
	for _, r := range strings.ToUpper(ref) {
		if r < 'A' || r > 'Z' {
			break
		}
		col = col*26 + int(r-'A'+1)
		letters++
	}
	if letters == 0 {
		return 0, false
	}
	return col - 1, true
}

func parseRange(ref string) ([4]int, bool) {
	parts := strings.Split(strings.TrimSpace(ref), ":")
	if len(parts) != 2 {
		return [4]int{}, false
	}
	r1, c1, ok := parseCellRef(parts[0])
	if !ok {
		return [4]int{}, false
	}
	r2, c2, ok := parseCellRef(parts[1])
	if !ok {
		return [4]int{}, false
	}
	if r2 < r1 {
		r1, r2 = r2, r1
	}
	if c2 < c1 {
		c1, c2 = c2, c1
	}
	return [4]int{r1, c1, r2, c2}, true
}

func parseCellRef(ref string) (int, int, bool) {
	col, ok := columnIndex(ref)
	if !ok {
		return 0, 0, false
	}
	digits := strings.TrimLeftFunc(ref, func(r rune) bool {
		return (r >= 'A' && r <= 'Z') || (r >= 'a' && r <= 'z')
	})
	row, err := strconv.Atoi(digits)
	if err != nil || row < 1 {
		return 0, 0, false
	}
	return row, col, true
}

// uniqueHeaders keeps column positions but makes repeated or blank labels
// stable, so a mapping source always resolves to one column.
func uniqueHeaders(header []string) []string {
	out := make([]string, len(header))
	used := map[string]bool{}
	counts := map[string]int{}
	for i, raw := range header {
		value := strings.TrimSpace(strings.TrimPrefix(raw, "\ufeff"))
		if value == "" {
			continue
		}
		if !used[value] {
			used[value] = true
			out[i] = value
			continue
		}
		for {
			counts[value]++
			candidate := fmt.Sprintf("%s (%d)", value, counts[value])
			if !used[candidate] {
				used[candidate] = true
				out[i] = candidate
				break
			}
		}
	}
	return out
}
