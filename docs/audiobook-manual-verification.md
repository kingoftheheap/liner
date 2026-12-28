# Audiobook tag source: manual verification (#33)

Needs internet (Audible US catalog). Work on a copy of the sample audiobook folder, never the original. Liner backs up files before writing, but a copy keeps the sample intact.

## A. Full book, all chapters present

1. Copy the sample folder (27 chapter files) to a scratch location.
2. In Liner, open the copy as a folder (File > Open).
3. Select all files (Cmd+A).
4. Click "Get Tags" in the toolbar.
5. Expect: the query is prefilled from the filenames (when the files have no Artist or Album tags, else from them; from the folder name when the filenames are generic like `track 01` or have nothing in common), the search has already run, and the results list is showing under the source picker and search box.
6. If the source isn't "Audible", choose it in the picker: the results reload for Audible, and the search field placeholder reads "Book title or author". Pick the first result.
7. Check the preview. Expect: 27 rows, each with a ticked checkbox, a file name, the chapter title, and a "mm:ss / mm:ss" length pair with matching lengths. No orange warning icons. The field row shows "Narrator → Composer" and no "Disc".
8. Click "Apply", then press Cmd+S to save.
9. Click 3 different files (first, middle, last). Expect in the Tag Panel: Title is the chapter title, Track matches the chapter order, Album and Artist are the book's, Composer is the narrator, and the cover is set.

## B. One file missing

1. Copy the sample folder again and delete file 02 (the 13-second "PDF Enhancement Notice" file) from the copy.
2. Open the copy, select all, Get Tags, Audible, search, pick the first result.
3. Check the preview. Expect: one entry under "Unmatched tracks:" (for the sample book this is "PDF Enhancement Notice"), and no shift: every remaining file is paired with the chapter of the same length.
4. Click "Apply", press Cmd+S, and check that the files after the gap kept their correct chapter titles.

## C. One concatenated file

1. Put a single file holding the whole book in a new folder and open it.
2. Select it, Get Tags, Audible, search, pick the first result.
3. Expect: the message "These files don't line up with the book's chapters — only book details and track order will be written." and no paired rows. The Apply button is enabled.
4. Click "Apply", press Cmd+S. Expect: Album, Artist, Album Artist, Date, Composer, Track and cover are set; Title is unchanged.

## D. Multi-chapter parts

1. Put a book's download parts (each part several whole chapters, e.g. 13 parts for a 39-chapter book) in a new folder, with names that sort in part order, and open it.
2. Select all files, Get Tags, Audible, search, pick the book.
3. Expect: the note "Each file holds several chapters, so its title names the first and last, like “Chapter 5 – Chapter 8”. To make one file per chapter, use Split by chapters below.", one row per file with a ticked checkbox, titles like "Opening Credits – Chapter 1" (a part holding one chapter shows just that title), and matching "file / chapters" lengths.
4. Click "Apply", press Cmd+S. Check Title and Track (1 to n) on the first, a middle, and the last file.
5. Shuffle the file names so they no longer sort in part order, reopen the folder, and Get Tags again. Expect: the message "These files don't line up with the book's chapters — only book details and track order will be written." and no paired rows.

## E. One file per chapter, names scrambled

1. Copy the sample folder again, rename its files to random letters, and make sure they have no Track tags. Give the folder the book's name.
2. Open the copy, select all, Get Tags, Audible, pick the book.
3. Expect: the note "The file names don't give an order, so each file was matched to the chapter of the same length." The rows are in chapter order, with matching lengths. Rows whose length is almost the same as another's have an orange triangle and are unticked.
4. Listen to the start of an unticked file and tick it if its chapter is right. Click "Apply", press Cmd+S, and check Title and Track on 3 files by listening to their start.

## F. Files whose names give no order, that don't line up

1. Copy the sample folder again, rename its files to random letters, make sure they have no Track tags, and join every two files into one so the files no longer match chapters.
2. Open the copy, select all, Get Tags, Audible, pick the book.
3. Expect: the message "These files don't line up with the book's chapters, and their names and Track tags don't give an order — only book details will be written."
4. Click "Apply", press Cmd+S. Expect: Album and Artist are set; Track is unchanged.

## Report

Note which steps differ from "Expect", with a screenshot of the preview for A7 and B3.
