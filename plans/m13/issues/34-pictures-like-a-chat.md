# 34 Pictures in messages: part of the page in Work, sent pictures in Chat

Status: resolved

Blocked by: [01](01-chat-markdown.md)

Asked for by the owner on 2027-01-02, with an answer of another assistant as the example.

## 1. In Work a picture, a diagram and a table look like boxes of code

**Now.** An SVG has a header "svg" with **Show source** and always lies on white paper. A diagram
has a frame, blue or white lines and sharp corners. A table has a frame and a grey head, and its
columns ignore `---:`. The boxes of a task list stand above their line, and the number of a list
touches its text.

**Want.** They belong to the page. An SVG is only the picture, with paper under it only where it
could not be read on the theme. Diagrams share one quiet palette with round nodes. A table has
lines between its rows and keeps the sides of its columns. The source of a picture is one tap away
once it is open on the whole screen.

**Done when.** Unit tests for the paper, widget tests for columns and tasks, goldens.

## 2. In Chat a picture is part of the text bubble

**Now.** A diagram or an SVG is drawn inside the bubble of its message, with the same header.

**Want.** It looks as if the pot had sent a picture: in a frame of its own between the texts,
without a word about its format. Pictures without a word between them are one album: two beside
each other, three with the first one wide, four in a square, and "+2" on the fourth when there are
more. A tap opens them all, starting at that one.

**Done when.** Unit tests for the split, widget tests for albums and for the menu of a message with
several texts, goldens.

## 3. Many diagrams stay source text, and some cannot be read

**Now.** A flowchart with a `subgraph`, a database, a pill or `A & B` shows its source and an error,
as does a diagram with a theme or front matter. In the dark theme a pie, a timeline and a sankey
are almost black on black; in the light one the bars of a chart are almost white.

**Want.** A flowchart is drawn with every bracket shape, nested subgraphs, `&`, links of any length,
Markdown words and names in any script. Long connections go around the nodes between their ends.
Settings that the app does not follow are ignored. All kinds of diagram share eight category colours
that stay apart for colour-blind readers, in each theme.

**Done when.** Unit tests for the syntax and the layout, a contrast test for the colours, goldens.

## Comments

- 2027-01-02: a diagram's decision stays a diamond, because the shape says something; its corners
  are round.
- A picture inside a list nested deeper than one level stays in the text.
- Picture files that a pot sends come with [15](15-files-in-chat.md) and use the same album.
- Scripts in a message stay off. Parts that can be operated are a decision of the owner (P75,
  P103).
