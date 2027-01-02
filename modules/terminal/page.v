module terminal

import buildcfg
import datastruct
import lib_allocator

// --- Original Ghostty Comments Start: src/terminal/page.zig
//
// Source: /Users/alexander/code/3rd/ghostty/src/terminal/page.zig
//
// The allocator to use for multi-codepoint grapheme data. We use
// a chunk size of 4 codepoints. It'd be best to set this empirically
// but it is currently set based on vibes. My thinking around 4 codepoints
// is that most skin-tone emoji are <= 4 codepoints, letter combiners
// are usually <= 4 codepoints, and 4 codepoints is a nice power of two
// for alignment.
// The allocator used for shared utf8-encoded strings within a page.
// Note the chunk size below is the minimum size of a single allocation
// and requires a single bit of metadata in our bitmap allocator. Therefore
// it should be tuned carefully (too small and we waste metadata, too large
// and we have fragmentation). We can probably use a better allocation
// strategy in the future.
//
// At the time of writing this, the strings table is only used for OSC8
// IDs and URIs. IDs are usually short and URIs are usually longer. I chose
// 32 bytes as a compromise between these two since it represents single
// domain links quite well and is not too wasteful for short IDs. We can
// continue to tune this as we see how it's used.
// Default number of hyperlinks we support.
//
// The cell multiplier is the number of cells per hyperlink entry that
// we support. A hyperlink can be longer than this multiplier; the multiplier
// just sets the total capacity to simplify adjustable size metrics.
// A page represents a specific section of terminal screen. The primary
// idea of a page is that it is a fully self-contained unit that can be
// serialized, copied, etc. as a convenient way to represent a section
// of the screen.
//
// This property is useful for renderers which want to copy just the pages
// for the visible portion of the screen, or for infinite scrollback where
// we may want to serialize and store pages that are sufficiently far
// away from the current viewport.
//
// Pages are always backed by a single contiguous block of memory that is
// aligned on a page boundary. This makes it easy and fast to copy pages
// around. Within the contiguous block of memory, the contents of a page are
// thoughtfully laid out to optimize primarily for terminal IO (VT streams)
// and to minimize memory usage.
// The alignment of our members. We want to ensure that the page
// alignment is always divisible by this.
// The backing memory for the page. A page is always made up of a
// a single contiguous block of memory that is aligned on a page
// boundary and is a multiple of the system page size.
// The array of rows in the page. The rows are always in row order
// (i.e. index 0 is the top row, index 1 is the row below that, etc.)
// The array of cells in the page. The cells are NOT in row order,
// but they are in column order. To determine the mapping of cells
// to row, you must use the `rows` field. From the pointer to the
// first column, all cells in that row are laid out in column order.
// Set to true when an operation is performed that dirties all rows in
// the page. See `Row.dirty` for more information on dirty tracking.
//
// NOTE: A value of false does NOT indicate that
//       the page has no dirty rows in it, only
//       that no full-page-dirtying operations
//       have occurred since it was last cleared.
// The string allocator for this page used for shared utf-8 encoded
// strings. Liveness of strings and memory management is deferred to
// the individual use case.
// The multi-codepoint grapheme data for this page. This is where
// any cell that has more than one codepoint will be stored. This is
// relatively rare (typically only emoji) so this defaults to a very small
// size and we force page realloc when it grows.
// The mapping of cell to grapheme data. The exact mapping is the
// cell offset to the grapheme data offset. Therefore, whenever a
// cell is moved (i.e. `erase`) then the grapheme data must be updated.
// Grapheme data is relatively rare so this is considered a slow
// path.
// The available set of styles in use on this page.
// The structures used for tracking hyperlinks within the page.
// The map maps cell offsets to hyperlink IDs and the IDs are in
// the ref counted set. The strings within the hyperlink structures
// are allocated in the string allocator.
// The current dimensions of the page. The capacity may be larger
// than this. This allows us to allocate a larger page than necessary
// and also to resize a page smaller without reallocating.
// The capacity of this page. This is the full size of the backing
// memory and is fixed at page creation time.
// If this is true then verifyIntegrity will do nothing. This is
// only present with runtime safety enabled.
// Initialize a new page, allocating the required backing memory.
// The size of the initialized page defaults to the full capacity.
//
// The backing memory is always allocated using mmap directly.
// You cannot use custom allocators with this structure because
// it is critical to performance that we use mmap.
// We use mmap directly to avoid Zig allocator overhead
// (small but meaningful for this path) and because a private
// anonymous mmap is guaranteed on Linux and macOS to be zeroed,
// which is a critical property for us.
// Initialize a new page using the given backing memory.
// It is up to the caller to not call deinit on these pages.
// We need to go through and initialize all the rows so that
// they point to a valid offset into the cells, since the rows
// zero-initialized aren't valid.
// Deinitialize the page, freeing any backing memory. Do NOT call
// this if you allocated the backing memory yourself (i.e. you used
// initBuf).
// Reinitialize the page with the same capacity.
// We zero the page memory as u64 instead of u8 because
// we can and it's empirically quite a bit faster.
// Temporarily pause integrity checks. This is useful when you are
// doing a lot of operations that would trigger integrity check
// violations but you know the page will end up in a consistent state.
// A helper that can be used to assert the integrity of the page
// when runtime safety is enabled. This is a no-op when runtime
// safety is disabled. This uses the libc allocator.
// Verifies the integrity of the page data. This is not fast,
// but it is useful for assertions, deserialization, etc. The
// allocator is only used for temporary allocations -- all memory
// is freed before this function returns.
//
// Integrity errors are also logged as warnings.
// Some things that seem like we should check but do not:
//
// - We do not check that the style ref count is exact, only that
//   it is at least what we see. We do this because some fast paths
//   trim rows without clearing data.
// - We do not check that styles seen is exactly the same as the
//   styles count in the page for the same reason as above.
// - We only check that we saw less graphemes than the total memory
//   used for the same reason as styles above.
//
// We don't run integrity checks on Valgrind because its soooooo slow,
// Valgrind is our integrity checker, and we run these during unit
// tests (non-Valgrind) anyways so we're verifying anyways.
// If a cell has grapheme data, it must be present in
// the grapheme map.
// It should not have grapheme data if it isn't marked.
// The grapheme_count check above is just an optimization
// to speed up integrity checks.
// If a cell has a style, it must be present in the styles
// set. Accessing it with `get` asserts that.
// Hyperlink ID should be valid. This just straight crashes
// if this fails due to assertions.
// It should not have hyperlink data if it isn't marked
// Spacer tails can't be at the start because they follow
// a wide char.
// Spacer tails must follow a wide char
// Spacer heads must be at the end
// The row must be wrapped
// Check row grapheme data
// If a cell in a row has grapheme data, the row must
// be marked as having grapheme data.
// Our graphemes seen should exactly match the grapheme count
// Verify all our styles have the correct ref count.
// Verify all our hyperlinks have the correct ref count.
// Verify there are no zombie styles, that is, styles in the
// set with ref counts > 0, which are not present in the page.
// NOTE: This is currently disabled because @qwerasd says that
// certain fast paths can cause this but its okay.
// Just 1 zombie style might be the cursor style, so ignore it.
// if (zombies > 1) {
//     log.warn(
//         "page integrity violation zombie styles count={}",
//         .{zombies},
//     );
//     return IntegrityError.ZombieStyles;
// }
// Clone the contents of this page. This will allocate new memory
// using the page allocator. If you want to manage memory manually,
// use cloneBuf.
// Clone the entire contents of this page.
//
// The buffer must be at least the size of self.memory.
// The entire concept behind a page is that everything is stored
// as offsets so we can do a simple linear copy of the backing
// memory and copy all the offsets and everything will work.
// This is a memcpy. We may want to investigate if there are
// faster ways to do this (i.e. copy-on-write tricks) but I suspect
// they'll be slower. I haven't experimented though.
// std.log.warn("copy bytes={}", .{self.memory.len});
// Compute the exact capacity required to store a range of rows from
// this page.
//
// The returned capacity will have the same number of columns as this
// page and the number of rows equal to the range given. The returned
// capacity is by definition strictly less than or equal to this
// page's capacity, so the layout is guaranteed to succeed.
//
// Preconditions:
// - Range must be at least 1 row
// - Start and end must be valid for this page
// Track unique IDs using a bitset. Both style IDs and hyperlink IDs
// are CellCountInt (u16), so we reuse this set for both to save
// stack memory (~8KB instead of ~16KB).
// Accumulators
// First pass: count styles and grapheme bytes
// Second pass: count hyperlinks and string bytes
// We count both unique hyperlinks (for hyperlink_set) and total
// hyperlink cells (for hyperlink_map capacity).
// Only count each unique hyperlink once for set sizing
// Get the hyperlink entry to compute string bytes
// The hyperlink_map capacity in layout() is computed as:
//   hyperlink_count * hyperlink_cell_multiplier (rounded to power of 2)
// We need enough hyperlink_bytes so that when layout() computes
// the map capacity, it can accommodate all hyperlink cells. This
// is unit tested.
// All the intCasts below are safe because we should have a
// capacity strictly less than or equal to this page's capacity.
// Clone the contents of another page into this page. The capacities
// can be different, but the size of the other page must fit into
// this page.
//
// The y_start and y_end parameters allow you to clone only a portion
// of the other page. This is useful for splitting a page into two
// or more pages.
//
// The column count of this page will always be the same as this page.
// If the other page has more columns, the extra columns will be
// truncated. If the other page has fewer columns, the extra columns
// will be zeroed.
// We should remain consistent
// Clone a single row from another page into this page.
// Clone a single row from another page into this page, supporting
// partial copy. cloneRowFrom calls this.
// This whole operation breaks integrity until the end.
// If our destination has styles or graphemes then we need to
// clear some state. This will free up the managed memory as well.
// Copy all the row metadata but keep our cells offset
// If we're not copying the full row then we want to preserve
// some original state from our dst row.
// Our cell offset remains the same
// If we have no managed memory in the source, then we can just
// copy it directly.
// This is an integrity check: if the row claims it doesn't
// have managed memory then all cells must also not have
// managed memory.
// We have managed memory, so we have to do a slower copy to
// get all of that right.
// Reset any managed memory markers on the cell so that we don't
// hit an integrity check if we have to return an error because
// the page can't fit the new memory.
// Copy the grapheme codepoints
// Safe to use setGraphemes because we cleared all
// managed memory for our destination cell range.
// Fast-path: same page we can add with the same id.
// Slow-path: get the hyperlink from the other page,
// add it, and migrate.
// If our page can't support an additional cell with
// a hyperlink then we have to return an error.
// The hyperlink map capacity needs to be increased.
// First check if the link already exists in our page,
// and increment its refcount if so, since we're about
// to use it.
// If we don't have this link in our page yet then
// we need to clone it over and add it to our set.
// Clone the link.
// The string alloc capacity needs to be increased.
// Add it, preferring to use the same ID as the other
// page, since this *probably* speeds up full-page
// clones.
//
// TODO(qwerasd): verify the assumption that `addWithId`
// is ever actually useful, I think it may not be.
// The hyperlink set capacity needs to be increased.
// The hyperlink set needs to be rehashed.
// If it's the same page we don't have to worry about
// copying the style, we can use the style ID directly.
// Slow path: Get the style from the other
// page and add it to this page's style set.
// The style set capacity needs to be increased.
// The style set needs to be rehashed.
// If we are growing columns, then we need to ensure spacer heads
// are cleared.
// Get a single row. y must be valid.
// Get the cells for a row.
// Get the row and cell for the given X/Y within this page.
// Move a cell from one location to another. This will replace the
// previous contents with a blank cell. Because this is a move, this
// doesn't allocate and can't fail.
// Clear our destination now matter what
// If src has no managed memory, this is very fast.
// Source has graphemes or hyperlinks...
// Required for moveGrapheme assertions
// The destination row has styles if any of the cells are styled
// Clear our source row now that the copy is complete. We can NOT
// use clearCells here because clearCells will garbage collect our
// styles and graphames but we moved them above.
//
// Zero the cells as u64s since empirically this seems
// to be a bit faster than using @memset(src_cells, .{})
// Swap two cells within the same row as quickly as possible.
// Graphemes are keyed by cell offset so we do have to move them.
// We do this first so that all our grapheme state is correct.
// Both had graphemes, so we have to manually swap
// Hyperlinks are keyed by cell offset.
// Both had hyperlinks, so we have to manually swap
// Copy the metadata. Note that we do NOT have to worry about
// styles because styles are keyed by ID and we're preserving the
// exact ref count and row state here.
// Clear the cells in the given row. This will reclaim memory used
// by graphemes and styles. Note that if the style cleared is still
// active, Page cannot know this and it will still be ref counted down.
// The best solution for this is to artificially increment the ref count
// prior to calling this function.
// If we have managed memory (styles, graphemes, or hyperlinks)
// in this row then we go cell by cell and clear them if present.
// If we have no left/right scroll region we can be sure
// that we've cleared all the graphemes, so we clear the
// flag, otherwise we use the update function to update.
// If we have no left/right scroll region we can be sure
// that we've cleared all the hyperlinks, so we clear the
// flag, otherwise we use the update function to update.
// If we have no left/right scroll region we can be sure
// that we've cleared all the styles, so we clear the
// flag, otherwise we use the update function to update.
// Zero the cells as u64s since empirically this seems
// to be a bit faster than using @memset(cells, .{})
// Returns the hyperlink ID for the given cell.
// Clear the hyperlink from the given cell.
//
// In order to update the hyperlink flag on the row, call
// `updateRowHyperlinkFlag` after you finish clearing any
// hyperlinks in the row.
// Get our ID
// Release our usage of this, free memory, unset flag
// Checks if the row contains any hyperlinks and sets
// the hyperlink flag to false if none are found.
//
// Call after removing hyperlinks in a row.
// string_alloc errors
// hyperlink_set errors
// Convert a hyperlink into a page entry, returning the ID.
//
// This does not de-dupe any strings, so if the URI, explicit ID,
// etc. is already in the strings table this will duplicate it.
//
// To release the memory associated with the given hyperlink,
// release the ID from the `hyperlink_set`. If the refcount reaches
// zero and the slot is needed then the context will reap the
// memory.
// Insert our URI into the page strings table.
// Allocate an ID for our page memory if we have to.
// Build our entry
// Put our hyperlink into the hyperlink set to get an ID
// Set the hyperlink for the given cell. If the cell already has a
// hyperlink, then this will handle memory management and refcount
// update for the prior hyperlink.
//
// DOES NOT increment the reference count for the new hyperlink!
//
// Caller is responsible for updating the refcount in the hyperlink
// set as necessary by calling `use` if the id was not acquired with
// `add`.
// The hyperlink map capacity needs to be increased.
// Always release the old hyperlink, because even if it's actually
// the same as the one we're setting, we'd end up double-counting
// if we left the reference count be, because the caller does not
// know whether it's the same and will have increased the count
// outside of this function.
// If the hyperlink matches then we don't need to do anything.
// It is possible for cell hyperlink to be false but row
// must never be false. The cell hyperlink can be false because
// in Terminal.print we clear the hyperlink for the cursor cell
// before writing the cell again, so if someone prints over
// a cell with a matching hyperlink this state can happen.
// This is tested in Terminal.zig.
// Set the hyperlink on the cell and in the map.
// Move the hyperlink from one cell to another. This can't fail
// because we avoid any allocations since we're just moving data.
// Destination must NOT have a hyperlink.
// NOTE: We must not set src/dst.hyperlink here because this
// function is used in various cases where we swap cell contents
// and its unsafe. The flip side: the caller must be careful
// to set the proper cell state to represent the move.
// Returns the number of hyperlinks in the page. This isn't the byte
// size but the total number of unique cells that have hyperlink data.
// Returns the hyperlink capacity for the page. This isn't the byte
// size but the number of unique cells that can have hyperlink data.
// Set the graphemes for the given cell. This asserts that the cell
// has no graphemes set, and only contains a single codepoint.
// The grapheme alloc capacity needs to be increased.
// The grapheme map capacity needs to be increased.
// Append a codepoint to the given cell as a grapheme.
// If this cell has no graphemes, we can go faster by knowing we
// need to allocate a new grapheme slice and update the map.
// The cell already has graphemes. We need to append to the existing
// grapheme slice and update the map.
// If our slice len doesn't divide evenly by the grapheme chunk
// length then we can utilize the additional chunk space.
// We are out of chunk space. There is no fast path here. We need
// to allocate a larger chunk. This is a very slow path. We expect
// most graphemes to fit within our chunk size.
// Free our old chunk
// Returns the codepoints for the given cell. These are the codepoints
// in addition to the first codepoint. The first codepoint is NOT
// included since it is on the cell itself.
// Move the graphemes from one cell to another. This can't fail
// because we avoid any allocations since we're just moving data.
//
// WARNING: This will NOT change the content_tag on the cells because
// there are scenarios where we want to move graphemes without changing
// the content tag. Callers beware but assertIntegrity should catch this.
// Clear the graphemes for a given cell.
//
// In order to update the grapheme flag on the row, call
// `updateRowGraphemeFlag` after you finish clearing any
// graphemes in the row.
// Get our entry in the map, which must exist
// Free our grapheme data
// Remove the entry
// Mark that we no longer have graphemes by changing the content tag.
// Checks if the row contains any graphemes and sets
// the grapheme flag to false if none are found.
//
// Call after removing graphemes in a row.
// Returns the number of graphemes in the page. This isn't the byte
// size but the total number of unique cells that have grapheme data.
// Returns the grapheme capacity for the page. This isn't the byte
// size but the number of unique cells that can have grapheme data.
// Checks if the row contains any styles and sets
// the styled flag to false if none are found.
//
// Call after removing styles in a row.
// Returns true if this page is dirty at all.
// The memory layout for a page given a desired minimum cols
// and rows size.
// Use divCeil to match GraphemeAlloc.layout() which uses alignForward,
// ensuring grapheme_map has capacity when grapheme_alloc has chunks.
// The standard capacity for a page that doesn't have special
// requirements. This is enough to support a very large number of cells.
// The standard capacity is chosen as the fast-path for allocation since
// pages of standard capacity use a pooled allocator instead of single-use
// mmaps.
// The size of this page.
// Capacity of this page.
//
// This capacity can be maxed out (every field max) and still fit
// within a 64-bit memory space. If you need more than this, you will
// need to split data across separate pages.
//
// For 32-bit systems, it is possible to overflow the addressable
// space and this is something we still need to address in the future
// likely by limiting the maximum capacity on 32-bit systems further.
// Number of columns and rows we can know about.
// Number of unique styles that can be used on this page.
// Number of bytes to allocate for hyperlink data. Note that the
// amount of data used for hyperlinks in total is more than this because
// hyperlinks use string data as well as a small amount of lookup metadata.
// This number is a rough approximation.
// Number of bytes to allocate for grapheme data.
// Number of bytes to allocate for strings.
// Returns the maximum number of columns that can be used with this
// capacity while still fitting at least one row. Returns null if even
// a single column cannot fit (which would indicate an unusable capacity).
//
// Note that this is the maximum number of columns that never increases
// the amount of memory the original capacity will take. If you modify
// the original capacity to add rows, then you can fit more columns.
// If we can't even fit the row metadata, return null
// We do the math of how many columns we can fit in the remaining
// bits ignoring the metadata of a row.
// Clamp to CellCountInt max
// Adjust the capacity parameters while retaining the same total size.
//
// Adjustments always happen by limiting the rows in the page. Everything
// else can grow. If it is impossible to achieve the desired adjustment,
// OutOfMemory is returned.
// The size per row is:
//   - The row metadata itself
//   - The cells per row (n=cols)
// If our rows go to zero then we can't fit any row metadata
// for the desired number of columns.
// Computes the number of bits available for rows and cells in the page.
//
// This is done by laying out the "meta" members (styles, graphemes,
// hyperlinks, strings) from the end of the page and finding where they
// start, which gives us the space available for rows and cells.
// The math below only works if there is no alignment gap between
// the end of the rows array and the start of the cells array.
//
// To guarantee this, we assert that Row's size is a multiple of
// Cell's alignment, so that any length array of Rows will end on
// a valid alignment for the start of the Cell array.
// Layout meta members from the end to find styles_start
// Multiply by 8 to convert bytes to bits
// The cells in the row offset from the page.
// True if this row is soft-wrapped. The first cell of the next
// row is a continuation of this row.
// True if the previous row to this one is soft-wrapped and
// this row is a continuation of that row.
// True if any of the cells in this row have multi-codepoint
// grapheme clusters. If this is true, some fast paths are not
// possible because erasing for example may need to clear existing
// grapheme data.
// True if any of the cells in this row have a ref-counted style.
// This can have false positives but never a false negative. Meaning:
// this will be set to true the first time a style is used, but it
// will not be set to false if the style is no longer used, because
// checking for that condition is too expensive.
//
// Why have this weird false positive flag at all? This makes VT operations
// that erase cells (such as insert lines, delete lines, erase chars,
// etc.) MUCH MUCH faster in the case that the row was never styled.
// At the time of writing this, the speed difference is around 4x.
// True if any of the cells in this row are part of a hyperlink.
// This is similar to styled: it can have false positives but never
// false negatives. This is used to optimize hyperlink operations.
// The semantic prompt state for this row.
//
// This is ONLY meant to note if there are ANY cells in this
// row that are part of a prompt. This is an optimization for more
// efficiently implementing jump-to-prompt operations.
//
// This may contain false positives but never false negatives. If
// this is set, you should still check individual cells to see if they
// have prompt semantics.
// True if this row contains a virtual placeholder for the Kitty
// graphics protocol. (U+10EEEE)
// Note: We keep this as memory-using even if the kitty graphics
// feature is disabled because we want to keep our padding and
// everything throughout the same.
// True if this row is dirty and requires a redraw. This is set to true
// by any operation that modifies the row's contents or position, and
// consumers of the page are expected to clear it when they redraw.
//
// Dirty status is only ever meant to convey that one or more cells in
// the row have changed visually. A cell which changes in a way that
// doesn't affect the visual representation may not be marked as dirty.
//
// Dirty tracking may have false positives but should never have false
// negatives. A false negative would result in a visual artifact on the
// screen.
// The semantic prompt state of the row. See `semantic_prompt`.
// No prompt cells in this row.
// Prompt cells exist in this row and this is a primary prompt
// line. A primary prompt line is one that is not a continuation
// and is the beginning of a prompt.
// Prompt cells exist in this row that had k=c set (continuation)
// line. This is used as a way to detect when a line should
// be considered part of some prior prompt. If no prior prompt
// is found, the last (most historical) prompt continuation line is
// considered the prompt.
// Returns true if this row has any managed memory outside of the
// row structure (graphemes, styles, etc.)
// Ordered on purpose for likelihood.
// A cell represents a single terminal grid cell.
//
// The zero value of this struct must be a valid cell representing empty,
// since we zero initialize the backing memory for a page.
// The content tag dictates the active tag in content and possibly
// some other behaviors.
// The content of the cell. This is a union based on content_tag.
// The codepoint that this cell contains. If `grapheme` is false,
// then this is the only codepoint in the cell. If `grapheme` is
// true, then this is the first codepoint in the grapheme cluster.
// The content is an empty cell with a background color.
// The style ID to use for this cell within the style map. Zero
// is always the default style so no lookup is required.
// The wide property of this cell, for wide characters. Characters in
// a terminal grid can only be 1 or 2 cells wide. A wide character
// is always next to a spacer. This is used to determine both the width
// and spacer properties of a cell.
// Whether this was written with the protection flag set.
// Whether this cell is a hyperlink. If this is true then you must
// look up the hyperlink ID in the page hyperlink_map and the ID in
// the hyperlink_set to get the actual hyperlink data.
// The semantic type of the content of this cell. This is used
// by the semantic prompt (OSC 133) set of sequences to understand
// boundary points for content.
// A single codepoint, could be zero to be empty cell.
// A codepoint that is part of a multi-codepoint grapheme cluster.
// The codepoint tag is active in content, but also expect more
// codepoints in the grapheme data.
// The cell has no text but only a background color. This is an
// optimization so that cells with only backgrounds don't take up
// style map space and also don't require a style map lookup.
// Not a wide character, cell width 1.
// Wide character, cell width 2.
// Spacer after wide character. Do not render.
// Spacer at the end of a soft-wrapped line to indicate that a wide
// character is continued on the next line.
// Regular output content, such as command output.
// Content that is part of user input, such as the command
// to execute at a prompt.
// Content that is part of prompt emitted by the interactive
// application, such as "user@host >"
// Helper to make a cell that just has a codepoint.
// We have to use this bitCast here to ensure that our memory is
// zeroed. Otherwise, the content below will leave some uninitialized
// memory in the packed union. Valgrind verifies this.
// Returns true if this cell represents a cell with text to render.
//
// Cases this returns false:
//   - Cell text is blank
//   - Cell is styled but only with a background color and no text
//   - Cell has a unicode placeholder for Kitty graphics protocol
// The width in grid cells that this cell takes up.
// Returns true if the cell has no text or styling.
// Textual cells are empty if they have no text and are narrow.
// The "narrow" requirement is because wide spacers are meaningful.
// Returns true if the set of cells has text in it.
// Uncomment this when you want to do some math.
// test "Page size calculator" {
//     const total_size = alignForward(
//         usize,
//         Page.layout(.{
//             .cols = 250,
//             .rows = 250,
//             .styles = 128,
//             .grapheme_bytes = 1024,
//         }).total_size,
//         std.heap.page_size_min,
//     );
//
//     std.log.warn("total_size={} pages={}", .{
//         total_size,
//         total_size / std.heap.page_size_min,
//     });
// }
//
// test "Page std size" {
//     // We want to ensure that the standard capacity is what we
//     // expect it to be. Changing this is fine but should be done with care
//     // so we fail a test if it changes.
//     const total_size = Page.layout(std_capacity).total_size;
//     try testing.expectEqual(@as(usize, 524_288), total_size); // 512 KiB
//     //const pages = total_size / std.heap.page_size_min;
// }
// Our intention is for a maxed-out capacity to always fit
// within a page layout without triggering runtime safety on any
// overflow. This simplifies some of our handling downstream of the
// call (relevant to: https://github.com/ghostty-org/ghostty/issues/10258)
// Note that a max capacity will exceed our max_page_size so we
// can't init a page with it, but it should layout.
// The zero value should be output type for semantic content.
// This is very important for our assumptions elsewhere.
// If we layout a page with 1 more row and it's still the same size
// then adjust is not producing enough rows.
// If we layout a page with 1 more row and it's still the same size
// then adjust is not producing enough rows.
// If we layout a page with 1 more row and it's still the same size
// then adjust is not producing enough rows.
// If we layout a page with 1 more row and it's still the same size
// then adjust is not producing enough rows.
// maxCols should be >= current cols (since current capacity is valid)
// Adjusting to maxCols should succeed with at least 1 row
// Adjusting to maxCols + 1 should fail
// Read it again
// One
// Two
// Clear it
// Clear it
// Write
// Clone
// Read it again
// Write again
// Read it again, should be unchanged
// Read the original
// Append some graphemes
// Clone it
// Write with some styles
// Clone it
// Write
// Clone
// Read it again
// Write again
// Read it again, should be unchanged
// Read the original
// Write
// Clone
// Read it again
// Write
// Clone
// Read it again
// Ensure our page can accommodate the capacity.
// Create a hyperlink.
// Fill the exact cap with cells.
// Clone the full page
// We should have the same number of hyperlinks
// Write
// Clone
// Read it again
// Write again
// Read it again, should be unchanged
// Read the original
// Clone
// Clone from page which has no graphemes.
// Read it again
// Write
// Clone
// Read it again
// Write
// Clone
// Read it again
// Write
// Clone
// Read it again
// We need to create a hyperlink.
// Write
// Hyperlink in a single cell
// Clone into the same page
// Read it again
// We need to create a hyperlink.
// Write
// Hyperlink in a single cell
// Clone into the same page
// Read it again
// Write
// New rows should have text
// Old row should be blank
// Write
// New rows should have text
// Old row should be blank
// Too slow, and not really necessary because the integrity tests are
// only run in debug builds and unit tests verify they work well enough.
// Write
// Too slow, and not really necessary because the integrity tests are
// only run in debug builds and unit tests verify they work well enough.
// Write
// Make invalid by unmarking the row
// Too slow, and not really necessary because the integrity tests are
// only run in debug builds and unit tests verify they work well enough.
// Upsert a style we'll use
// Write
// The original style add would have incremented the
// ref count too, so release it to balance that out.
// Too slow, and not really necessary because the integrity tests are
// only run in debug builds and unit tests verify they work well enough.
// Upsert a style we'll use
// Write
// The original style add would have incremented the
// ref count too, so release it to balance that out.
// Miss a ref
// Too slow, and not really necessary because the integrity tests are
// only run in debug builds and unit tests verify they work well enough.
// Too slow, and not really necessary because the integrity tests are
// only run in debug builds and unit tests verify they work well enough.
// Empty page: all capacity fields should be 0 (except cols/rows)
// No styles: capacity should be 0
// Add one style to a cell
// One unique style - capacity accounts for load factor
// Add same style to another cell (duplicate) - capacity unchanged
// Add a different style
// Two unique styles - capacity accounts for load factor
// Style outside the row range should not be counted
// Full range includes the new style
// Verify clone works with exact capacity and produces same result
// Regression test: verify a single style can be cloned with exact capacity.
// This tests that capacityForCount properly accounts for ID 0 being reserved.
// Add exactly one style to row 0
// exactRowCapacity for just row 0 should give capacity for 1 style
// Create a new page with exact capacity and clone
// This must not fail with StyleSetOutOfMemory
// Verify the style was cloned correctly
// Style our first row
// Fill cells with styles until we get OOM, but limit to a reasonable count
// to avoid overflow when computing capacityForCount near maxInt
// Verify we added a meaningful number of styles
// Capacity should be at least count (adjusted for load factor)
// No graphemes: capacity should be 0
// Add one grapheme (1 codepoint) to a cell - rounds up to grapheme_chunk
// 1 codepoint = 4 bytes, rounds up to grapheme_chunk (16)
// Add another grapheme to a different cell - should sum
// 2 graphemes, each 1 codepoint = 2 * grapheme_chunk
// Add a larger grapheme (multiple codepoints) that fits in one chunk
// First two cells: 2 * grapheme_chunk
// Third cell: 3 codepoints = 12 bytes, rounds up to grapheme_chunk
// Grapheme outside the row range should not be counted
// Full range includes the new grapheme
// Verify clone works with exact capacity and produces same result
// Add a grapheme larger than one chunk (grapheme_chunk_len = 4 codepoints)
// Add 6 codepoints - requires 2 chunks (6 * 4 = 24 bytes, rounds up to 32)
// 6 codepoints = 24 bytes, alignForward(24, 16) = 32
// Verify clone works with exact capacity and produces same result
// No hyperlinks: capacity should be 0
// Add one hyperlink with implicit ID
// Create and add hyperlink entry
// 1 hyperlink - capacity accounts for load factor
// URI "https://example.com" = 19 bytes, rounds up to string_chunk (32)
// Add same hyperlink to another cell (duplicate ID) - capacity unchanged
// Use the same hyperlink ID for another cell
// Add a different hyperlink with explicit ID
// 2 hyperlinks - capacity accounts for load factor
// First URI: 19 bytes -> 32, Second URI: 30 bytes -> 32, Explicit ID: 10 bytes -> 32
// Hyperlink outside the row range should not be counted
// Full range includes the new hyperlink
// Third URI: 27 bytes -> 32
// Verify clone works with exact capacity and produces same result
// Regression test: verify a single hyperlink can be cloned with exact capacity.
// This tests that capacityForCount properly accounts for ID 0 being reserved.
// Add exactly one hyperlink to row 0
// exactRowCapacity for just row 0 should give capacity for 1 hyperlink
// Create a new page with exact capacity and clone
// This must not fail with HyperlinkSetOutOfMemory
// Verify the hyperlink was cloned correctly
// A single hyperlink spanning many cells requires hyperlink_map capacity
// based on cell count, not unique hyperlink count.
// Add one hyperlink spanning all 50 columns in row 0
// Apply same hyperlink to remaining cells in row 0
// exactRowCapacity must account for 50 hyperlink cells, not just 1 unique hyperlink
// The hyperlink_bytes must be large enough that layout() computes sufficient
// hyperlink_map capacity. With hyperlink_cell_multiplier=16, we need at least
// ceil(50/16) = 4 hyperlink entries worth of bytes for the map.
// Create a new page with exact capacity and clone - must not fail
// This must not fail with HyperlinkMapOutOfMemory
// Verify all hyperlinks were cloned correctly
//
// --- Original Ghostty Comments End: src/terminal/page.zig

// Page represents a specific section of terminal screen. The primary
// idea of a page is that it is a fully self-contained unit that can be
// serialized, copied, etc. as a convenient way to represent a section
// of the screen.
//
// This property is useful for renderers which want to copy just the pages
// for the visible portion of the screen, or for infinite scrollback where
// we may want to serialize and store pages that are sufficiently far
// away from the current viewport.
//
// Translated from Ghostty's terminal/page.zig to V.
// In Zig, pages use a single contiguous mmap'd block with offset-based
// addressing. In V, we use V arrays and maps with GC-managed memory.

// ============================================================
// Constants
// ============================================================

// The allocator to use for multi-codepoint grapheme data. We use
// a chunk size of 4 codepoints. It'd be best to set this empirically
// but it is currently set based on vibes. My thinking around 4 codepoints
// is that most skin-tone emoji are <= 4 codepoints, letter combiners
// are usually <= 4 codepoints, and 4 codepoints is a nice power of two
// for alignment.
const grapheme_chunk_len = 4

// Chunk size in bytes for grapheme data.
const grapheme_chunk = grapheme_chunk_len * 4 // sizeof(u32)

// Default grapheme bytes capacity. The standard production page overrides
// this to 8192 below; an ordinary Capacity literal uses Ghostty's 64 chunks.
const grapheme_bytes_default = u32(1024)

// The allocator used for shared utf8-encoded strings within a page.
// Note the chunk size below is the minimum size of a single allocation.
// At the time of writing this, the strings table is only used for OSC8
// IDs and URIs. IDs are usually short and URIs are usually longer. I chose
// 32 bytes as a compromise between these two since it represents single
// domain links quite well and is not too wasteful for short IDs.
const string_chunk_len = 32
const string_chunk = string_chunk_len
const string_bytes_default = u32(2048)

// Default number of hyperlinks we support.
//
// The cell multiplier is the number of cells per hyperlink entry that
// we support. A hyperlink can be longer than this multiplier; the multiplier
// just sets the total capacity to simplify adjustable size metrics.
const hyperlink_count_default = 4
const hyperlink_cell_multiplier = 16
const hyperlink_set_item_size = uint(48)
const hyperlink_bytes_default = u16(hyperlink_count_default * hyperlink_set_item_size)

// Kitty graphics protocol Unicode placeholder / virtual placement codepoint.
// Codepoint reserved by the Kitty graphics protocol for virtual image
// placements. This lives in terminal because kitty imports terminal in the V
// module graph, while Terminal.printCell must recognize the value.
pub const kitty_unicode_placeholder = u32(0x10EEEE)

// Standard capacity for a new page.
const std_capacity = PageCapacity{
	cols:            215
	rows:            215
	styles:          128
	hyperlink_bytes: 192
	grapheme_bytes:  8192
	string_bytes:    2048
}

// Number of pages to preheat the pool with.
const page_preheat = 1

fn compact_capacity(cols u16, rows u16) PageCapacity {
	target_rows := if rows > 48 { rows } else { u16(48) }
	return PageCapacity{
		cols:            cols
		rows:            target_rows
		styles:          16
		hyperlink_bytes: 0
		grapheme_bytes:  256
		string_bytes:    0
	}
}

// StyleSet is the page-facing specialization of Ghostty's bounded,
// reference-counted style set. The adapter keeps Page's u32 style-ID API
// while the underlying implementation uses the canonical u16 StyleId.
pub struct StyleSet {
pub mut:
	set     GenericRefCountedSet[StoredStyle, u16, u16, StoredStyleContext]
	base    &u8 = unsafe { nil }
	last_id u16
}

fn style_set_init(buf OffsetBuf, layout GenericRefSetLayout[u16]) StyleSet {
	return StyleSet{ set: generic_ref_set_init[StoredStyle, u16, u16, StoredStyleContext](buf, layout, StoredStyleContext{}), base: buf.base }
}

@[direct_array_access]
pub fn (mut self StyleSet) add(style CellStyle) !u32 {
	mut items := self.set.items_view(self.base)
	mut buckets := self.set.table_view(self.base)
	stored := store_style(style)

	// Fast path: repeated/consecutive style hits the cached ID without hashing or probing.
	if self.last_id > 0 && self.last_id < self.set.next_id {
		mut last_item := unsafe { &items[self.last_id] }
		if last_item.meta.ref_count > 0 && stored_style_eql(&stored, &last_item.value) {
			last_item.meta.ref_count = ref_set_add_checked(last_item.meta.ref_count, u16(1))
			return u32(self.last_id)
		}
	}

	// Trim dead items from the end of the list.
	for self.set.next_id > 1 && items[self.set.next_id - 1].meta.ref_count == 0 {
		self.set.next_id -= 1
		self.set.delete_item(self.base, self.set.next_id)
	}

	hash := stored.hash()
	if self.set.layout.table_cap > 0 {
		table_mask := u64(self.set.layout.table_mask)
		max_probe := int(self.set.max_psl) + 1
		for i in 0 .. max_probe {
			p := int((hash + u64(i)) & table_mask)
			id := buckets[p]
			if id == 0 {
				break
			}
			mut item := unsafe { &items[id] }
			if item.meta.psl < u16(i) {
				break
			}
			if item.meta.psl == u16(i) && item.meta.ref_count > 0
				&& stored_style_eql(&stored, &item.value) {
				item.meta.ref_count = ref_set_add_checked(item.meta.ref_count, u16(1))
				self.last_id = id
				return u32(id)
			}
		}
	}

	if self.set.psl_stats[31] > 0 {
		return error('out of memory: psl_stats overflow')
	}

	mut new_id := self.set.next_id
	if self.set.next_id >= u16(self.set.layout.cap) {
		if self.set.living < uint(f64(self.set.layout.cap) * 0.9) {
			mut dead_id := u16(0)
			limit := int(self.set.next_id)
			mut start := int(self.set.dead_scan_hint)
			if start < 1 || start >= limit {
				start = 1
			}
			for i in start .. limit {
				if items[i].meta.ref_count == 0 {
					dead_id = u16(i)
					break
				}
			}
			if dead_id == 0 && start > 1 {
				for i in 1 .. start {
					if items[i].meta.ref_count == 0 {
						dead_id = u16(i)
						break
					}
				}
			}
			if dead_id > 0 {
				self.set.dead_scan_hint = if int(dead_id) + 1 < limit {
					u16(int(dead_id) + 1)
				} else {
					u16(1)
				}
				self.set.delete_item(self.base, dead_id)
				new_id = dead_id
			} else {
				return error('needs rehash')
			}
		} else {
			return error('out of memory')
		}
	}

	mut held_id := new_id
	mut held_psl := u16(0)
	mut held_ref := u16(0)
	mut chosen_id := new_id
	mut new_bucket := u16(0)
	mut new_psl := u16(0)
	table_mask := u64(self.set.layout.table_mask)

	for i in 0 .. int(self.set.layout.table_cap) - 1 {
		p := u16((hash + u64(i)) & table_mask)
		id := buckets[p]
		if id == 0 {
			buckets[p] = held_id
			if held_id == new_id {
				new_bucket = p
				new_psl = held_psl
			} else {
				items[held_id].meta.bucket = p
				items[held_id].meta.psl = held_psl
			}
			self.set.psl_stats[held_psl] += 1
			if held_psl > self.set.max_psl {
				self.set.max_psl = held_psl
			}
			break
		}

		mut cur_item := unsafe { &items[id] }
		item_ref := cur_item.meta.ref_count
		item_psl := cur_item.meta.psl

		if item_ref == 0 {
			self.set.psl_stats[item_psl] -= 1
			items[id] = GenericRefSetItem[StoredStyle, u16, u16]{
				meta: GenericRefSetItemMeta[u16, u16]{
					bucket: u16(~u64(0))
				}
			}
			if id < new_id {
				chosen_id = id
			}
			buckets[p] = held_id
			if held_id == new_id {
				new_bucket = p
				new_psl = held_psl
			} else {
				items[held_id].meta.bucket = p
				items[held_id].meta.psl = held_psl
			}
			self.set.psl_stats[held_psl] += 1
			if held_psl > self.set.max_psl {
				self.set.max_psl = held_psl
			}
			break
		}

		if item_psl < held_psl || (item_psl == held_psl && item_ref < held_ref) {
			buckets[p] = held_id
			if held_id == new_id {
				new_bucket = p
				new_psl = held_psl
			} else {
				items[held_id].meta.bucket = p
				items[held_id].meta.psl = held_psl
			}
			self.set.psl_stats[held_psl] += 1
			if held_psl > self.set.max_psl {
				self.set.max_psl = held_psl
			}
			held_id = id
			held_ref = item_ref
			self.set.psl_stats[item_psl] -= 1
			held_psl = item_psl
		}

		held_psl += 1
	}

	buckets[new_bucket] = chosen_id
	items[chosen_id] = GenericRefSetItem[StoredStyle, u16, u16]{
		value: stored
		meta:  GenericRefSetItemMeta[u16, u16]{
			bucket:    new_bucket
			psl:       new_psl
			ref_count: 1
		}
	}
	self.set.living += 1
	if chosen_id == self.set.next_id {
		self.set.next_id += 1
	}
	self.last_id = chosen_id
	return u32(chosen_id)
}

pub fn (mut self StyleSet) add_with_id(style CellStyle, id u32) !u32 {
	if id == 0 || id > max_u16 { return self.add(style) }
	res := self.set.add_with_id(self.base, store_style(style), u16(id))!.id
	self.last_id = res
	return u32(res)
}

@[inline]
pub fn (mut self StyleSet) use_style(id u32) {
	self.set.use_item(self.base, u16(id))
	self.last_id = u16(id)
}

@[inline]
pub fn (mut self StyleSet) use_multiple(id u32, n u16) {
	self.set.use_multiple(self.base, u16(id), n)
	self.last_id = u16(id)
}

@[inline]
pub fn (mut self StyleSet) release(id u32) { self.set.release(self.base, u16(id)) }

@[direct_array_access]
fn (mut self StyleSet) release_cells(cells []CellData) {
	// Release each contiguous style span once. The default style
	// has no reference count, even on partially styled rows.
	mut i := 0
	for i < cells.len {
		id := cells[i].style_id
		i++
		if id == default_style_id {
			// A colored prefix can mark an otherwise empty row styled.
			// Skip groups of default cells without branching per column.
			for i + 4 <= cells.len && (cells[i].style_id | cells[i + 1].style_id
				| cells[i + 2].style_id | cells[i + 3].style_id) == default_style_id {
				i += 4
			}
			continue
		}
		start := i - 1
		for i < cells.len && cells[i].style_id == id {
			i++
		}
		self.set.release_multiple(self.base, u16(id), u16(i - start))
	}
}

pub fn (self &StyleSet) get(id u32) CellStyle { return self.set.get(self.base, u16(id)).style() }

pub fn (self &StyleSet) count() uint { return self.set.count() }

pub fn (self &StyleSet) live_ids() []u32 {
	mut ids := []u32{}
	for id, item in self.set.items_view(self.base) {
		if id > 0 && item.meta.ref_count > 0 { ids << u32(id) }
	}
	return ids
}

pub fn (self &StyleSet) ref_count(id u32) u16 { return self.set.ref_count(self.base, u16(id)) }

pub fn StyleSet.capacity_for_count(count uint) uint { return rcs_capacity_for_count(count) }

pub fn (self &StyleSet) capacity() uint { return self.set.layout.cap }

pub fn (self &StyleSet) items() []RefCountedSetItem {
	mut result := []RefCountedSetItem{cap: int(self.set.layout.cap)}
	for item in self.set.items_view(self.base) {
		result << RefCountedSetItem{ value: item.value.style(), meta: RefCountedSetItemMeta{ bucket: item.meta.bucket, psl: item.meta.psl, ref_count: item.meta.ref_count } }
	}
	return result
}

// ============================================================
// IntegrityError
// ============================================================

pub enum IntegrityError {
	zero_row_count
	zero_col_count
	unmarked_grapheme_row
	missing_grapheme_data
	invalid_grapheme_count
	unmarked_grapheme_cell
	missing_style
	unmarked_style_row
	mismatched_style_ref
	invalid_style_count
	missing_hyperlink_data
	mismatched_hyperlink_ref
	unmarked_hyperlink_cell
	unmarked_hyperlink_row
	invalid_spacer_tail_location
	invalid_spacer_head_location
	unwrapped_spacer_head
	non_blank_marked_blank
}

enum PageCloneError {
	style_set_out_of_memory
	grapheme_map_out_of_memory
	grapheme_alloc_out_of_memory
	string_alloc_out_of_memory
	hyperlink_set_out_of_memory
	hyperlink_set_needs_rehash
	hyperlink_map_out_of_memory
}

// ============================================================
// PageCapacity - describes how many cols/rows a page can hold
// ============================================================

// Capacity of a page.
//
// This capacity can be maxed out (every field max) and still fit
// within a page layout. V's GC owns the actual arrays, but these fields
// retain Ghostty's exact logical contiguous-page layout and accounting.
pub struct PageCapacity {
pub mut:
	// Number of columns and rows we can know about.
	cols u16 = 80
	rows u16 = 128
	// Number of unique styles that can be used on this page.
	styles u16 = 16
	// Number of bytes to allocate for hyperlink set entries.
	hyperlink_bytes u16 = hyperlink_bytes_default
	// Number of bytes to allocate for grapheme data.
	grapheme_bytes u32 = grapheme_bytes_default
	// Number of bytes to allocate for shared strings.
	string_bytes u32 = string_bytes_default
}

// Requested changes to a page capacity. Capacity.adjust preserves the
// original backing size and derives all dependent fields from this request.
pub struct PageCapacityAdjustment {
pub:
	cols ?u16
}

// Bit sizes of the packed Row and Cell structs in Ghostty's page.zig.
// Both are `packed struct(u64)`, so they are exactly 64 bits each. We
// model our grid "budget" using these to faithfully reproduce the
// row-limiting behavior of Capacity.adjust even though V uses GC-managed
// memory rather than a single contiguous mmap'd block.
const row_bit_size = uint(64)
const cell_bit_size = uint(64)

const page_row_size = uint(8)
const page_cell_size = uint(8)
const page_style_item_size = uint(36)

// PageSetLayout is the layout shared by Ghostty's specialized
// RefCountedSet instances. Item sizes differ for styles and hyperlinks.
pub struct PageSetLayout {
pub:
	cap         uint
	table_cap   uint
	table_mask  u16
	table_start uint
	items_start uint
	total_size  uint
}

// PageLayout mirrors Page.Layout in the pinned Ghostty source. Offsets and
// sizes describe the Zig backing allocation rather than V object storage.
pub struct PageLayout {
pub:
	total_size            uint
	rows_start            uint
	rows_size             uint
	cells_start           uint
	cells_size            uint
	styles_start          uint
	styles_layout         PageSetLayout
	grapheme_alloc_start  uint
	grapheme_alloc_layout BitmapAllocatorLayout
	grapheme_map_start    uint
	grapheme_map_layout   HashMapLayout
	string_alloc_start    uint
	string_alloc_layout   BitmapAllocatorLayout
	hyperlink_map_start   uint
	hyperlink_map_layout  HashMapLayout
	hyperlink_set_start   uint
	hyperlink_set_layout  PageSetLayout
	capacity              PageCapacity
}

fn page_align_forward(value uint, alignment uint) uint {
	return (value + alignment - 1) & ~(alignment - 1)
}

fn page_align_backward(value uint, alignment uint) uint {
	return value & ~(alignment - 1)
}

// page_memory_alignment is Zig's `std.heap.page_size_min`: 16 KiB on arm64
// Darwin and 4 KiB on the other targets Witty builds for (x86_64 Darwin,
// Linux).
fn page_memory_alignment() uint {
	$if macos && arm64 {
		return 16384
	} $else {
		return 4096
	}
}

fn page_ceil_power_of_two(value uint) uint {
	if value <= 1 {
		return 1
	}
	mut result := uint(1)
	for result < value {
		result <<= 1
	}
	return result
}

fn page_set_layout(cap uint, item_size uint, item_alignment uint) PageSetLayout {
	// RefCountedSet.Layout.init asserts this because the u16 ID must address
	// every table bucket. This helper is the page-backed form of that layout.
	assert cap <= 65536

	if cap == 0 {
		return PageSetLayout{}
	}

	table_cap := page_ceil_power_of_two(cap)
	items_cap := table_cap * 13 / 16
	table_start := uint(0)
	table_end := table_start + table_cap * 2
	items_start := page_align_forward(table_end, item_alignment)
	return PageSetLayout{
		cap:         items_cap
		table_cap:   table_cap
		table_mask:  u16(table_cap - 1)
		table_start: table_start
		items_start: items_start
		total_size:  items_start + items_cap * item_size
	}
}

// layout computes the exact byte layout used by the pinned Zig Page.
pub fn Page.layout(cap PageCapacity) PageLayout {
	rows_start := uint(0)
	rows_size := uint(cap.rows) * page_row_size
	rows_end := rows_start + rows_size

	cells_start := page_align_forward(rows_end, page_cell_size)
	cells_size := uint(cap.cols) * uint(cap.rows) * page_cell_size
	cells_end := cells_start + cells_size

	styles_layout := page_set_layout(uint(cap.styles), page_style_item_size, 4)
	styles_start := page_align_forward(cells_end, 8)
	styles_end := styles_start + styles_layout.total_size

	grapheme_alloc_layout := bitmap_allocator_layout(uint(cap.grapheme_bytes), grapheme_chunk)
	grapheme_alloc_start := page_align_forward(styles_end, 8)
	grapheme_alloc_end := grapheme_alloc_start + grapheme_alloc_layout.total_size

	grapheme_count := if cap.grapheme_bytes == 0 {
		uint(0)
	} else {
		page_ceil_power_of_two((uint(cap.grapheme_bytes) + uint(grapheme_chunk) - 1) / uint(grapheme_chunk))
	}
	grapheme_map_layout := layout_for_capacity(u32(grapheme_count), 4, 16, 4, 8)
	grapheme_map_start := page_align_forward(grapheme_alloc_end, 8)
	grapheme_map_end := grapheme_map_start + grapheme_map_layout.total_size

	string_alloc_layout := bitmap_allocator_layout(uint(cap.string_bytes), string_chunk)
	string_alloc_start := page_align_forward(grapheme_map_end, 8)
	string_alloc_end := string_alloc_start + string_alloc_layout.total_size

	hyperlink_count := uint(cap.hyperlink_bytes) / hyperlink_set_item_size
	hyperlink_set_layout := page_set_layout(hyperlink_count, hyperlink_set_item_size, 8)
	hyperlink_set_start := page_align_forward(string_alloc_end, 8)
	hyperlink_set_end := hyperlink_set_start + hyperlink_set_layout.total_size

	hyperlink_map_count := if hyperlink_count == 0 {
		uint(0)
	} else {
		page_ceil_power_of_two(hyperlink_count * hyperlink_cell_multiplier)
	}
	hyperlink_map_layout := layout_for_capacity(u32(hyperlink_map_count), 4, 2, 4, 2)
	hyperlink_map_start := page_align_forward(hyperlink_set_end, 4)
	hyperlink_map_end := hyperlink_map_start + hyperlink_map_layout.total_size

	return PageLayout{
		total_size:            page_align_forward(hyperlink_map_end, page_memory_alignment())
		rows_start:            rows_start
		rows_size:             rows_size
		cells_start:           cells_start
		cells_size:            cells_size
		styles_start:          styles_start
		styles_layout:         styles_layout
		grapheme_alloc_start:  grapheme_alloc_start
		grapheme_alloc_layout: grapheme_alloc_layout
		grapheme_map_start:    grapheme_map_start
		grapheme_map_layout:   grapheme_map_layout
		string_alloc_start:    string_alloc_start
		string_alloc_layout:   string_alloc_layout
		hyperlink_map_start:   hyperlink_map_start
		hyperlink_map_layout:  hyperlink_map_layout
		hyperlink_set_start:   hyperlink_set_start
		hyperlink_set_layout:  hyperlink_set_layout
		capacity:              cap
	}
}

// Computes the number of bits available for rows and cells in the page.
//
// This lays out metadata members backward from the aligned page end exactly
// as Ghostty does, exposing all alignment slack to the row/cell grid.
fn (self PageCapacity) available_bits_for_grid() uint {
	l := Page.layout(self)
	hyperlink_map_start := page_align_backward(l.total_size - l.hyperlink_map_layout.total_size, 4)
	hyperlink_set_start := page_align_backward(hyperlink_map_start - l.hyperlink_set_layout.total_size, 8)
	string_alloc_start := page_align_backward(hyperlink_set_start - l.string_alloc_layout.total_size, 8)
	grapheme_map_start := page_align_backward(string_alloc_start - l.grapheme_map_layout.total_size, 8)
	grapheme_alloc_start := page_align_backward(grapheme_map_start - l.grapheme_alloc_layout.total_size, 8)
	styles_start := page_align_backward(grapheme_alloc_start - l.styles_layout.total_size, 8)
	return styles_start * 8
}

// Returns the maximum number of columns that can be used with this
// capacity while still fitting at least one row. Returns none if even
// a single column cannot fit (which would indicate an unusable capacity).
//
// Note that this is the maximum number of columns that never increases
// the amount of memory the original capacity will take.
pub fn (self PageCapacity) max_cols() ?u16 {
	available_bits := self.available_bits_for_grid()

	// If we can't even fit the row metadata, return none.
	if available_bits <= row_bit_size {
		return none
	}

	// We do the math of how many columns we can fit in the remaining
	// bits ignoring the metadata of a row.
	remaining_bits := available_bits - row_bit_size
	max_cols := remaining_bits / cell_bit_size

	// Clamp to CellCountInt (u16) max.
	if max_cols > uint(max_u16) {
		return max_u16
	}
	return u16(max_cols)
}

// Adjust the capacity parameters while retaining the same total size.
//
// Adjustments always happen by limiting the rows in the page. Everything
// else can grow. If it is impossible to achieve the desired adjustment
// (rows would go to zero), an error is returned.
pub fn (self PageCapacity) adjust(req PageCapacityAdjustment) !PageCapacity {
	mut adjusted := self
	if cols := req.cols {
		available_bits := self.available_bits_for_grid()

		// Each packed row consists of its metadata and n packed cells.
		bits_per_row := row_bit_size + cell_bit_size * uint(cols)
		new_rows := available_bits / bits_per_row

		// If our rows go to zero then we can't fit any row metadata
		// for the desired number of columns.
		if new_rows == 0 {
			return error('OutOfMemory')
		}

		adjusted.cols = cols
		assert new_rows <= uint(max_u16)
		adjusted.rows = u16(new_rows)
	}
	return adjusted
}

const max_u16 = u16(65535)

// ============================================================
// PageSize - actual used size within a page
// ============================================================

pub struct PageSize {
pub mut:
	cols u16
	rows u16
}

struct GraphemeAllocation {
mut:
	len    uint
	offset u32
}

// ============================================================
// Page - a page of terminal rows
// ============================================================

@[heap]
pub struct Page {
pub mut:
	memory []u8

	// The array of rows in the page. The rows are always in row order
	// (i.e. index 0 is the top row, index 1 is the row below that, etc.)
	rows []RowData

	// Set to true when an operation is performed that dirties all rows
	// in the page. See RowData.dirty for more information on dirty tracking.
	//
	// NOTE: A value of false does NOT indicate that
	//       the page has no dirty rows in it, only
	//       that no full-page-dirtying operations
	//       have occurred since it was last cleared.
	dirty bool

	// The current dimensions of the page. The capacity may be larger
	// than this. This allows us to allocate a larger page than necessary
	// and also to resize a page smaller without reallocating.
	size PageSize

	// The capacity of this page. This is the full size of the backing
	// memory and is fixed at page creation time.
	capacity PageCapacity

	// The available set of styles in use on this page.
	styles StyleSet

	// Multi-codepoint graphemes use a bounded bitmap allocator and a sparse
	// cell-offset map, matching the two page-owned source structures.
	grapheme_alloc BitmapAllocator
	grapheme_map   PageOffsetMap[GraphemeAllocation]

	// The structures used for tracking hyperlinks within the page.
	// The map maps cell positions to hyperlink IDs and the IDs are in
	// the ref counted set.
	hyperlink_set HyperlinkSet
	hyperlink_map PageOffsetMap[u16] // byte cell offset -> hyperlink ID

	// A nesting counter used by multi-step mutations that temporarily leave
	// the page inconsistent.
	pause_integrity_checks uint
}

fn alloc_unmanaged_rows(count uint) []RowData {
	if count == 0 {
		return []RowData{}
	}
	ptr := unsafe { C.calloc(count, sizeof(RowData)) }
	if isnil(ptr) {
		panic('OutOfMemory allocating Page rows')
	}
	return lib_allocator.borrowed_array[RowData](unsafe { &RowData(ptr) }, int(count),
		int(count))
}

fn ensure_unmanaged_rows(mut rows []RowData, needed uint) []RowData {
	if needed == 0 {
		free_unmanaged_rows(mut rows)
		return rows
	}
	if !isnil(rows.data) && rows.cap >= int(needed) {
		return lib_allocator.borrowed_array[RowData](unsafe { &RowData(rows.data) },
			int(needed), rows.cap)
	}
	free_unmanaged_rows(mut rows)
	return alloc_unmanaged_rows(needed)
}

fn free_unmanaged_rows(mut rows []RowData) {
	if !isnil(rows.data) {
		unsafe { C.free(rows.data) }
	}
	rows = []RowData{}
}

// Initialize a new page, allocating the required backing memory.
// The size of the initialized page defaults to the full capacity.
pub fn Page.init(cap PageCapacity) !Page {
	layout := Page.layout(cap)
	assert layout.total_size % page_memory_alignment() == 0
	memory := C.witty_page_mmap(layout.total_size)
	if isnil(memory) { return error('OutOfMemory') }
	return Page.init_buf(OffsetBuf.init(unsafe { &u8(memory) }), layout)
}

pub fn Page.init_buf(buf OffsetBuf, layout PageLayout) Page {
	mut rows := alloc_unmanaged_rows(uint(layout.capacity.rows))
	return Page.init_buf_with_rows(buf, layout, mut rows)
}

fn Page.init_buf_with_rows(buf OffsetBuf, layout PageLayout, mut rows []RowData) Page {
	assert uint(buf.start()) % page_memory_alignment() == 0
	assert sizeof(CellData) == 8 && sizeof(PageRowHeader) == 8
	assert sizeof(GenericRefSetItem[StoredStyle, u16, u16]) == page_style_item_size
	cap := layout.capacity
	rows = ensure_unmanaged_rows(mut rows, uint(cap.rows))
	mut headers := lib_allocator.borrowed_array[PageRowHeader](buf.member(layout.rows_start).ptr(buf.base), int(cap.rows), int(cap.rows))
	for y in 0 .. int(cap.rows) {
		offset := buf.member(layout.cells_start + uint(y) * uint(cap.cols) * sizeof(CellData))
		headers[y] = PageRowHeader{ cells_offset: u32(offset.offset) }
		rows[y] = RowData{ header: unsafe { &headers[y] }, cells: lib_allocator.borrowed_array[CellData](offset.ptr(buf.base), int(cap.cols), int(cap.cols)) }
	}
	return Page{
		memory:         lib_allocator.borrowed_array[u8](buf.start(), int(layout.total_size), int(layout.total_size))
		rows:           rows
		capacity:       cap
		size:           PageSize{ cols: cap.cols, rows: cap.rows }
		styles:         style_set_init(buf.add(layout.styles_start), generic_ref_set_layout[StoredStyle, u16, u16](uint(cap.styles)))
		grapheme_alloc: BitmapAllocator.init_buf(grapheme_chunk, buf.add(layout.grapheme_alloc_start), layout.grapheme_alloc_layout)
		grapheme_map:   page_offset_map_init[GraphemeAllocation](buf.add(layout.grapheme_map_start), layout.grapheme_map_layout)
		hyperlink_set:  hyperlink_set_init_buf(buf.add(layout.hyperlink_set_start), layout.hyperlink_set_layout, buf.add(layout.string_alloc_start), layout.string_alloc_layout)
		hyperlink_map:  page_offset_map_init[u16](buf.add(layout.hyperlink_map_start), layout.hyperlink_map_layout)
	}
}

pub fn (mut self Page) deinit() {
	free_unmanaged_rows(mut self.rows)
	C.witty_page_munmap(self.memory.data, uint(self.memory.len))
	self = Page{}
}

pub fn (mut self Page) reinit() {
	memory := self.memory
	mut existing_rows := unsafe { self.rows }
	buf := OffsetBuf.init(unsafe { &u8(memory.data) })
	layout := Page.layout(self.capacity)
	assert layout.total_size <= uint(memory.len)
	unsafe { vmemset(memory.data, 0, memory.len) }
	self = Page.init_buf_with_rows(buf, layout, mut existing_rows)
	self.memory = memory
}

// Verifies the integrity of the page data. This is not fast,
// but it is useful for assertions, deserialization, etc.
//
// Integrity errors are also logged as warnings.
pub fn (self &Page) verify_integrity() ?IntegrityError {
	if self.pause_integrity_checks > 0 {
		return none
	}
	// Some things that seem like we should check but do not:
	//
	// - We do not check that the style ref count is exact, only that
	//   it is at least what we see. We do this because some fast paths
	//   trim rows without clearing data.
	// - We do not check that styles seen is exactly the same as the
	//   styles count in the page for the same reason as above.
	// - We only check that we saw less graphemes than the total memory
	//   used for the same reason as styles above.
	//
	if self.size.cols == 0 {
		return IntegrityError.zero_col_count
	}
	if self.size.rows == 0 {
		return IntegrityError.zero_row_count
	}

	mut graphemes_seen := 0
	total_graphemes := self.grapheme_count()
	total_hyperlinks := self.hyperlink_count()
	total_styles := self.styles.count()
	mut styles_seen := map[u32]uint{}
	mut hyperlinks_seen := map[u32]uint{}

	for y in 0 .. int(self.size.rows) {
		if y >= self.rows.len {
			break
		}
		row := self.rows[y]
		if row.header.blank {
			if row.header.styled || row.header.grapheme || row.header.hyperlink
				|| row.header.kitty_virtual_placeholder {
				return IntegrityError.non_blank_marked_blank
			}
			for x in 0 .. int(self.size.cols) {
				if x < row.cells.len && !row.cells[x].is_zero() {
					return IntegrityError.non_blank_marked_blank
				}
			}
			if total_graphemes == 0 && total_hyperlinks == 0 {
				continue
			}
		}
		graphemes_start := graphemes_seen

		for x in 0 .. int(self.size.cols) {
			if x >= row.cells.len {
				break
			}
			cell := row.cells[x]
			if cell.is_zero() && total_graphemes == 0 && total_hyperlinks == 0 {
				continue
			}

			if cell.has_grapheme() {
				key := self.cell_key_at(uint(y), uint(x))
				// If a cell has grapheme data, it must be present in the
				// grapheme map.
				if !self.grapheme_map.contains(key) {
					return IntegrityError.missing_grapheme_data
				}
				graphemes_seen++
			} else if total_graphemes > 0 {
				key := self.cell_key_at(uint(y), uint(x))
				// It should not have grapheme data if it isn't marked.
				if self.grapheme_map.contains(key) {
					return IntegrityError.unmarked_grapheme_cell
				}
			}

			if cell.style_id != default_style_id {
				if !row.header.styled {
					return IntegrityError.unmarked_style_row
				}
				styles_seen[cell.style_id] = styles_seen[cell.style_id] + 1
			}

			if cell.has_hyperlink {
				key := self.cell_key_at(uint(y), uint(x))
				if !self.hyperlink_map.contains(key) {
					return IntegrityError.missing_hyperlink_data
				}
				if !row.header.hyperlink {
					return IntegrityError.unmarked_hyperlink_row
				}
				hl_id := self.hyperlink_map.get(key) or { panic('missing page map entry') }
				hyperlinks_seen[hl_id] = hyperlinks_seen[hl_id] + 1
			} else if total_hyperlinks > 0 {
				// It should not have hyperlink data if it isn't marked.
				key := self.cell_key_at(uint(y), uint(x))
				if self.hyperlink_map.contains(key) {
					return IntegrityError.unmarked_hyperlink_cell
				}
			}

			// Check spacer validity.
			match cell.wide {
				.narrow, .wide {}
				.spacer_tail {
					// Spacer tails can't be at the start because they follow
					// a wide char.
					if x == 0 {
						return IntegrityError.invalid_spacer_tail_location
					}
					// Spacer tails must follow a wide char.
					prev := row.cells[x - 1]
					if prev.wide != .wide {
						return IntegrityError.invalid_spacer_tail_location
					}
				}
				.spacer_head {
					// Spacer heads must be at the end.
					if x != int(self.size.cols) - 1 {
						return IntegrityError.invalid_spacer_head_location
					}
					// The row must be wrapped.
					if !row.header.wrap {
						return IntegrityError.unwrapped_spacer_head
					}
				}
			}
		}

		// Check row grapheme data.
		if graphemes_seen > graphemes_start {
			// If a cell in a row has grapheme data, the row must
			// be marked as having grapheme data.
			if !row.header.grapheme {
				return IntegrityError.unmarked_grapheme_row
			}
		}
	}

	// Our graphemes seen should not exceed the grapheme count.
	if graphemes_seen > total_graphemes {
		return IntegrityError.invalid_grapheme_count
	}

	// Verify all our styles have the correct ref count.
	if total_styles > 0 {
		for style_id, count in styles_seen {
			rc := self.styles.ref_count(style_id)
			if rc < count {
				return IntegrityError.mismatched_style_ref
			}
		}
	}

	// Verify all our hyperlinks have the correct ref count.
	if total_hyperlinks > 0 {
		for hl_id, count in hyperlinks_seen {
			rc := self.hyperlink_set.ref_count(HyperlinkId(hl_id))
			if rc < count {
				return IntegrityError.mismatched_hyperlink_ref
			}
		}
	}

	return none
}

// A helper that verifies integrity and panics on violation. Like the
// upstream slow_runtime_safety gate, this is skipped in production builds.
pub fn (self &Page) assert_integrity() {
	if !buildcfg.slow_runtime_safety {
		return
	}
	if violation := self.verify_integrity() {
		panic('page integrity violation: ${violation}')
	}
}

// Temporarily pause or resume integrity checks around multi-step mutations.
pub fn (mut self Page) pause_integrity_checks(pause bool) {
	if !buildcfg.slow_runtime_safety { return }
	if pause {
		self.pause_integrity_checks += 1
	} else {
		assert self.pause_integrity_checks > 0
		self.pause_integrity_checks -= 1
	}
}

// Clone the contents of this page. This creates a deep copy.
pub fn (self &Page) clone() !Page {
	memory := C.witty_page_mmap(uint(self.memory.len))
	if isnil(memory) { return error('OutOfMemory') }
	return self.clone_buf(lib_allocator.borrowed_array[u8](memory, self.memory.len, self.memory.len))
}

pub fn (self &Page) clone_buf(buf []u8) Page {
	assert buf.len >= self.memory.len
	assert uint(buf.data) % page_memory_alignment() == 0
	unsafe { vmemcpy(buf.data, self.memory.data, self.memory.len) }
	mut result := *self
	result.memory = lib_allocator.borrowed_array[u8](buf.data, self.memory.len, self.memory.len)
	result.rebind_views()
	return result
}

fn (mut self Page) rebind_views() {
	base := unsafe { &u8(self.memory.data) }
	layout := Page.layout(self.capacity)
	mut headers := lib_allocator.borrowed_array[PageRowHeader](unsafe { base + layout.rows_start }, int(self.capacity.rows), int(self.capacity.rows))
	self.rows = alloc_unmanaged_rows(uint(self.capacity.rows))
	for y in 0 .. self.rows.len {
		self.rows[y] = RowData{ header: unsafe { &headers[y] }, cells: lib_allocator.borrowed_array[CellData](unsafe { base + headers[y].cells_offset }, int(self.capacity.cols), int(self.capacity.cols)) }
	}
	self.styles.base = base
	self.grapheme_map.base = base
	self.hyperlink_map.base = base
	self.grapheme_alloc.rebind(base)
	self.hyperlink_set.rebind(base)
}

// Compute the exact capacity required to store a range of rows from
// this page.
//
// The returned capacity will have the same number of columns as this
// page and the number of rows equal to the range given.
//
// Preconditions:
// - Range must be at least 1 row
// - Start and end must be valid for this page
pub fn (self &Page) exact_row_capacity(y_start uint, y_end uint) PageCapacity {
	assert y_start < y_end
	assert y_end <= uint(self.size.rows)

	// Track unique style IDs.
	mut style_ids := map[u32]bool{}
	mut grapheme_bytes := uint(0)

	// First pass: count styles and grapheme bytes.
	for y in y_start .. y_end {
		row := self.rows[int(y)]
		for x in 0 .. int(self.size.cols) {
			cell := row.cells[x]
			if cell.style_id != default_style_id {
				style_ids[cell.style_id] = true
			}
			if cell.has_grapheme() {
				if cps := self.lookup_grapheme_at(y, uint(x)) {
					grapheme_bytes += self.grapheme_alloc.bytes_required(uint(sizeof(u32)), uint(cps.len))
				}
			}
		}
	}

	styles_cap := StyleSet.capacity_for_count(uint(style_ids.keys().len))

	// Second pass: size both the hyperlink set and its cell-to-ID map, and
	// count the page-owned URI/explicit-ID string allocations once per link.
	mut hyperlink_ids := map[HyperlinkId]bool{}
	mut hyperlink_cells := uint(0)
	mut string_bytes := uint(0)
	for y in y_start .. y_end {
		row := self.rows[int(y)]
		for x in 0 .. int(self.size.cols) {
			if !row.cells[x].has_hyperlink {
				continue
			}

			hyperlink_cells++
			id := self.lookup_hyperlink(&row.cells[x]) or { continue }
			if id in hyperlink_ids {
				continue
			}
			hyperlink_ids[id] = true

			entry := self.hyperlink_set.get(id)
			string_bytes += page_align_forward(uint(entry.uri.len), string_chunk)
			match entry.id {
				HyperlinkExplicitId {
					string_bytes += page_align_forward(uint(entry.id.value.len), string_chunk)
				}
				else {}
			}
		}
	}

	hyperlink_set_cap := HyperlinkSet.capacity_for_count(uint(hyperlink_ids.keys().len))
	hyperlink_map_min := (hyperlink_cells + uint(hyperlink_cell_multiplier) - 1) / uint(hyperlink_cell_multiplier)
	hyperlink_cap := if hyperlink_set_cap > hyperlink_map_min {
		hyperlink_set_cap
	} else {
		hyperlink_map_min
	}
	assert y_end - y_start <= uint(max_u16)
	assert styles_cap <= uint(max_u16)
	assert hyperlink_cap * hyperlink_set_item_size <= uint(max_u16)
	assert grapheme_bytes <= uint(max_u32)
	assert string_bytes <= uint(max_u32)

	return PageCapacity{
		cols:            self.size.cols
		rows:            u16(y_end - y_start)
		styles:          u16(styles_cap)
		hyperlink_bytes: u16(hyperlink_cap * hyperlink_set_item_size)
		grapheme_bytes:  u32(grapheme_bytes)
		string_bytes:    u32(string_bytes)
	}
}

// Clone the contents of another page into this page. The capacities
// can be different, but the size of the other page must fit into
// this page.
//
// The y_start and y_end parameters allow you to clone only a portion
// of the other page. This is useful for splitting a page into two
// or more pages.
//
// The column count of this page will always be the same as this page.
// If the other page has more columns, the extra columns will be
// truncated. If the other page has fewer columns, the extra columns
// will be zeroed.
pub fn (mut self Page) clone_from(other &Page, y_start uint, y_end uint) ! {
	assert y_start <= y_end
	assert y_end <= uint(other.size.rows)
	assert y_end - y_start <= uint(self.size.rows)
	assert y_end <= uint(other.rows.len)
	assert y_end - y_start <= uint(self.rows.len)

	count := y_end - y_start
	for i in uint(0) .. count {
		self.clone_row_from(other, i, y_start + i)!
	}
	self.assert_integrity()
}

// Clone a single row from another page into this page.
pub fn (mut self Page) clone_row_from(other &Page, dst_row_idx uint, src_row_idx uint) ! {
	if clone_error := self.try_clone_row_from(other, dst_row_idx, src_row_idx) {
		return error('${clone_error}')
	}
}

// Clone a single row from another page into this page, supporting
// partial copy. clone_row_from calls this.
pub fn (mut self Page) clone_partial_row_from(other &Page, dst_row_idx uint, src_row_idx uint, x_start uint, x_end_req uint) ! {
	if clone_error := self.try_clone_partial_row_from(other, dst_row_idx, src_row_idx, x_start, x_end_req) {
		return error('${clone_error}')
	}
}

fn (mut self Page) try_clone_row_from(other &Page, dst_row_idx uint, src_row_idx uint) ?PageCloneError {
	return self.try_clone_partial_row_from(other, dst_row_idx, src_row_idx, 0, uint(self.size.cols))
}

// Failable core of clone_partial_row_from. PageList consumes this result to
// grow a bounded style set and retry, matching Ghostty's cloneRowFrom callers.
fn (mut self Page) try_clone_partial_row_from(other &Page, dst_row_idx uint, src_row_idx uint, x_start uint, x_end_req uint) ?PageCloneError {
	// Cloning updates row flags, managed maps, allocators, and cell markers in
	// stages. Match Page.clonePartialRowFrom by suspending checks until every
	// stage (including an error return) has left the page consistent.
	self.pause_integrity_checks(true)
	defer {
		self.pause_integrity_checks(false)
		self.assert_integrity()
	}

	assert src_row_idx < uint(other.rows.len)
	assert dst_row_idx < uint(self.rows.len)

	cell_len := uint(if self.size.cols < other.size.cols {
		self.size.cols
	} else {
		other.size.cols
	})
	x_end := if x_end_req < cell_len { x_end_req } else { cell_len }
	assert x_start <= x_end

	src_row := other.rows[src_row_idx]
	mut dst_row := &self.rows[dst_row_idx]

	full_row := x_start == 0 && x_end == uint(self.size.cols) && uint(other.size.cols) <= uint(self.size.cols)
	if src_row.header.blank {
		if !dst_row.header.blank {
			self.clear_cells(dst_row_idx, x_start, x_end)
		}
		if full_row {
			mut header := *src_row.header
			header.cells_offset = dst_row.header.cells_offset
			header.blank = true
			unsafe { *dst_row.header = header }
		}
		return none
	}

	// If our destination has styles or graphemes then we need to
	// clear some state.
	if dst_row.managed_memory() {
		self.clear_cells(dst_row_idx, x_start, x_end)
	}

	// Copy all the row metadata but keep our cells offset.
	{
		mut header := *src_row.header
		if x_end - x_start < uint(self.size.cols) {
			header.wrap = dst_row.header.wrap
			header.wrap_continuation = dst_row.header.wrap_continuation
			header.grapheme = dst_row.header.grapheme
			header.hyperlink = dst_row.header.hyperlink
			header.styled = dst_row.header.styled
			header.dirty = header.dirty || dst_row.header.dirty
		}
		header.blank = false
		header.cells_offset = dst_row.header.cells_offset
		unsafe { *dst_row.header = header }
	}

	// Copy cells.
	same_page := unsafe { voidptr(other) == voidptr(&self) }
	if !src_row.header.grapheme && !src_row.header.hyperlink && !src_row.header.kitty_virtual_placeholder {
		count := int(x_end - x_start)
		if count > 0 {
			if !src_row.header.styled {
				unsafe {
					vmemcpy(&dst_row.cells[int(x_start)], &src_row.cells[int(x_start)],
						count * int(sizeof(CellData)))
				}
			} else {
				mut last_src_sid := default_style_id
				mut last_dst_sid := default_style_id
				mut xi := int(x_start)
				end_i := int(x_end)
				for xi < end_i {
					src_sid := src_row.cells[xi].style_id
					mut run := 1
					for xi + run < end_i && src_row.cells[xi + run].style_id == src_sid {
						run++
					}
					mut dst_sid := default_style_id
					if src_sid != default_style_id {
						if same_page {
							dst_sid = src_sid
							self.styles.use_multiple(dst_sid, u16(run))
						} else if src_sid == last_src_sid && last_src_sid != default_style_id {
							dst_sid = last_dst_sid
							self.styles.use_multiple(dst_sid, u16(run))
						} else {
							src_style := other.styles.get(src_sid)
							dst_sid = self.styles.add_with_id(src_style, src_sid) or {
								return .style_set_out_of_memory
							}
							if run > 1 {
								self.styles.use_multiple(dst_sid, u16(run - 1))
							}
							last_src_sid = src_sid
							last_dst_sid = dst_sid
						}
						dst_row.header.styled = true
					}
					unsafe {
						vmemcpy(&dst_row.cells[xi], &src_row.cells[xi],
							run * int(sizeof(CellData)))
					}
					if dst_sid != src_sid {
						for k in 0 .. run {
							dst_row.cells[xi + k].style_id = dst_sid
						}
					}
					xi += run
				}
			}
		}
		if self.size.cols > other.size.cols {
			last_idx := int(other.size.cols) - 1
			if last_idx >= 0 && last_idx < dst_row.cells.len {
				if dst_row.cells[last_idx].wide == .spacer_head {
					dst_row.cells[last_idx].wide = .narrow
				}
			}
		}
		return none
	}

	for xi in x_start .. x_end {
		src_cell := src_row.cells[xi]
		dst_row.cells[xi] = CellData{
			codepoint:        src_cell.codepoint
			content_tag:      if src_cell.content_tag == .codepoint_grapheme {
				ContentTag.codepoint
			} else {
				src_cell.content_tag
			}
			wide:             src_cell.wide
			is_protected:     src_cell.is_protected
			semantic_content: src_cell.semantic_content
		}

		// Copy graphemes.
		if src_cell.has_grapheme() {
			cps := other.lookup_grapheme_at(src_row_idx, xi) or {
				panic('grapheme source cell is missing its page mapping')
			}
			dst_key := self.cell_key_at(dst_row_idx, xi)
			offset := self.grapheme_alloc.alloc(uint(cps.len) * uint(sizeof(u32))) or {
				return .grapheme_alloc_out_of_memory
			}
			if self.grapheme_map.contains(dst_key) || self.grapheme_count() >= self.grapheme_capacity() {
				self.grapheme_alloc.release(offset, uint(cps.len) * uint(sizeof(u32)))
				return .grapheme_map_out_of_memory
			}
			self.grapheme_map.put(dst_key, GraphemeAllocation{
				offset: u32(self.grapheme_alloc.chunks_offset.offset) + u32(offset)
				len:    uint(cps.len)
			})
			self.write_graphemes(offset, cps)
			dst_row.cells[xi].content_tag = .codepoint_grapheme
			dst_row.header.grapheme = true
		}

		// Copy hyperlinks.
		if src_cell.has_hyperlink {
			src_key := other.cell_key_at(src_row_idx, xi)
			if other.hyperlink_map.contains(src_key) {
				dst_key := self.cell_key_at(dst_row_idx, xi)
				if !self.hyperlink_map.contains(dst_key) && self.hyperlink_count() >= self.hyperlink_capacity() {
					return .hyperlink_map_out_of_memory
				}
				src_hl_id := other.hyperlink_map.get(src_key) or { panic('missing page map entry') }
				mut hl_id := HyperlinkId(0)
				if same_page {
					// Same page: reuse the hyperlink ID.
					self.hyperlink_set.use_link(src_hl_id)
					hl_id = src_hl_id
				} else {
					// Different page: deduplicate before allocating page-owned
					// strings, then prefer the source ID for a new entry.
					src_link := other.hyperlink_set.get(src_hl_id)
					if existing_id := self.hyperlink_set.lookup(&src_link) {
						self.hyperlink_set.use_link(existing_id)
						hl_id = existing_id
					} else {
						hl_id = self.hyperlink_set.add_with_id(src_link, src_hl_id) or {
							match err.msg() {
								'strings out of memory' {
									return .string_alloc_out_of_memory
								}
								'set needs rehash' {
									return .hyperlink_set_needs_rehash
								}
								else {
									return .hyperlink_set_out_of_memory
								}
							}
						}
					}
				}
				self.hyperlink_map.put(dst_key, u16(hl_id))
				dst_row.cells[xi].has_hyperlink = true
				dst_row.header.hyperlink = true
			} else {
				panic('hyperlinked source cell is missing its page mapping')
			}
		}

		// Copy styles.
		if src_cell.style_id != default_style_id {
			if same_page {
				// Same page: use the same style ID.
				dst_row.cells[xi].style_id = src_cell.style_id
				self.styles.use_style(src_cell.style_id)
			} else {
				// Different page: add the style to our set.
				src_style := other.styles.get(src_cell.style_id)
				dst_row.cells[xi].style_id = self.styles.add_with_id(src_style, src_cell.style_id) or {
					return .style_set_out_of_memory
				}
			}
			dst_row.header.styled = true
		}

		// Copy Kitty virtual placeholder status.
		if src_cell.codepoint() == kitty_unicode_placeholder {
			dst_row.header.kitty_virtual_placeholder = true
		}
	}

	// If we are growing columns, then we need to ensure spacer heads
	// are cleared.
	if self.size.cols > other.size.cols {
		last_idx := int(other.size.cols) - 1
		if last_idx >= 0 && last_idx < dst_row.cells.len {
			if dst_row.cells[last_idx].wide == .spacer_head {
				dst_row.cells[last_idx].wide = .narrow
			}
		}
	}
	return none
}

// Get a single row. y must be valid.
pub fn (self &Page) get_row(y uint) &RowData {
	assert y < uint(self.size.rows)
	return &self.rows[y]
}

// Get the cells for a row.
pub fn (self &Page) get_cells(row &RowData) []CellData {
	$if !prod {
		first := uint(voidptr(unsafe { &self.rows[0] }))
		last := uint(voidptr(unsafe { &self.rows[self.rows.len - 1] }))
		assert uint(voidptr(row)) >= first
		assert uint(voidptr(row)) <= last
	}
	return row.cells[..int(self.size.cols)]
}

// Get the row and cell for the given X/Y within this page.
pub struct RowAndCell {
pub mut:
	row  &RowData  = unsafe { nil }
	cell &CellData = unsafe { nil }
}

pub fn (mut self Page) get_row_and_cell(x uint, y uint) RowAndCell {
	assert y < uint(self.size.rows)
	assert x < uint(self.size.cols)
	return RowAndCell{
		row:  unsafe { &self.rows[y] }
		cell: unsafe { &self.rows[y].cells[x] }
	}
}

// Move cells from one location to another. This will replace the
// previous contents with a blank cell. Because this is a move, this
// doesn't allocate and can't fail.
pub fn (mut self Page) move_cells(src_row_idx uint, src_left uint, dst_row_idx uint, dst_left uint, len uint) {
	defer { self.assert_integrity() }
	assert src_row_idx < uint(self.size.rows)
	assert dst_row_idx < uint(self.size.rows)
	assert src_left + len <= uint(self.size.cols)
	assert dst_left + len <= uint(self.size.cols)

	// Clear our destination no matter what.
	self.clear_cells(dst_row_idx, dst_left, dst_left + len)

	mut src_row := &self.rows[src_row_idx]
	mut dst_row := &self.rows[dst_row_idx]

	if src_row.header.blank {
		return
	}
	dst_row.header.blank = false

	// If src has no graphemes or hyperlinks, styles are page-local IDs so we
	// can single-copy the entire cell span directly.
	if !src_row.header.grapheme && !src_row.header.hyperlink {
		if len > 0 {
			if src_row_idx == dst_row_idx {
				unsafe {
					C.memmove(&dst_row.cells[dst_left], &src_row.cells[src_left],
						len * sizeof(CellData))
				}
			} else {
				unsafe {
					vmemcpy(&dst_row.cells[dst_left], &src_row.cells[src_left],
						int(len) * int(sizeof(CellData)))
				}
			}
		}
		if src_row.header.styled && !dst_row.header.styled {
			if len == uint(self.size.cols) {
				dst_row.header.styled = true
			} else {
				for i in 0 .. len {
					if dst_row.cells[dst_left + i].style_id != default_style_id {
						dst_row.header.styled = true
						break
					}
				}
			}
		}
		if src_row.header.kitty_virtual_placeholder && !dst_row.header.kitty_virtual_placeholder {
			if len == uint(self.size.cols) {
				dst_row.header.kitty_virtual_placeholder = true
			} else {
				for i in 0 .. len {
					if dst_row.cells[dst_left + i].codepoint() == kitty_unicode_placeholder {
						dst_row.header.kitty_virtual_placeholder = true
						break
					}
				}
			}
		}
	} else {
		// Source has graphemes or hyperlinks...
		for i in 0 .. len {
			si := src_left + i
			di := dst_left + i
			src_cell := src_row.cells[si]
			dst_row.cells[di] = src_cell

			if src_cell.has_grapheme() {
				dst_row.cells[di].content_tag = .codepoint
				self.move_grapheme(src_row_idx, si, dst_row_idx, di)
				src_row.cells[si].content_tag = .codepoint
				dst_row.cells[di].content_tag = .codepoint_grapheme
				dst_row.header.grapheme = true
			}
			if src_cell.has_hyperlink {
				dst_row.cells[di].has_hyperlink = false
				self.move_hyperlink(src_row_idx, si, dst_row_idx, di)
				src_row.cells[si].has_hyperlink = false
				dst_row.cells[di].has_hyperlink = true
				dst_row.header.hyperlink = true
			}
			if src_cell.codepoint() == kitty_unicode_placeholder {
				dst_row.header.kitty_virtual_placeholder = true
			}
		}
		if src_row.header.styled && !dst_row.header.styled {
			for i in 0 .. len {
				if dst_row.cells[dst_left + i].style_id != default_style_id {
					dst_row.header.styled = true
					break
				}
			}
		}
	}

	// Clear source row cells. We can NOT use clear_cells here because
	// clear_cells will garbage collect our styles and graphemes but we
	// moved them above.
	if len > 0 {
		unsafe { vmemset(&src_row.cells[src_left], 0, int(len) * int(sizeof(CellData))) }
	}
	if len == uint(self.size.cols) {
		src_row.header.grapheme = false
		src_row.header.hyperlink = false
		src_row.header.styled = false
		src_row.header.kitty_virtual_placeholder = false
		src_row.header.blank = true
	}
}

// Swap two cells within the same row as quickly as possible.
pub fn (mut self Page) swap_cells(row_idx uint, src_x uint, dst_x uint) {
	defer { self.assert_integrity() }
	assert row_idx < uint(self.size.rows)
	assert src_x < uint(self.size.cols)
	assert dst_x < uint(self.size.cols)
	mut row := &self.rows[row_idx]
	if row.header.blank {
		return
	}

	// Graphemes are keyed by cell, so we do have to move them.
	src_has_grapheme := row.cells[src_x].has_grapheme()
	dst_has_grapheme := row.cells[dst_x].has_grapheme()
	if src_has_grapheme || dst_has_grapheme {
		src_key := self.cell_key_at(row_idx, src_x)
		dst_key := self.cell_key_at(row_idx, dst_x)
		if src_has_grapheme && dst_has_grapheme {
			src_allocation := self.grapheme_map.get(src_key) or {
				panic('swapped grapheme cell is missing its page mapping')
			}
			dst_allocation := self.grapheme_map.get(dst_key) or {
				panic('swapped grapheme cell is missing its page mapping')
			}
			self.grapheme_map.put(src_key, dst_allocation)
			self.grapheme_map.put(dst_key, src_allocation)
		} else if src_has_grapheme {
			self.move_grapheme(row_idx, src_x, row_idx, dst_x)
		} else {
			self.move_grapheme(row_idx, dst_x, row_idx, src_x)
		}
	}

	// Hyperlinks are keyed by cell position, so swap map entries.
	src_has_hl := row.cells[src_x].has_hyperlink
	dst_has_hl := row.cells[dst_x].has_hyperlink
	if src_has_hl || dst_has_hl {
		src_key := self.cell_key_at(row_idx, src_x)
		dst_key := self.cell_key_at(row_idx, dst_x)
		if src_has_hl && dst_has_hl {
			src_hl := self.hyperlink_map.get(src_key) or {
				panic('swapped hyperlink cell is missing its page mapping')
			}
			dst_hl := self.hyperlink_map.get(dst_key) or {
				panic('swapped hyperlink cell is missing its page mapping')
			}
			self.hyperlink_map.put(src_key, dst_hl)
			self.hyperlink_map.put(dst_key, src_hl)
		} else if src_has_hl {
			self.move_hyperlink(row_idx, src_x, row_idx, dst_x)
		} else {
			self.move_hyperlink(row_idx, dst_x, row_idx, src_x)
		}
	}

	// Swap the cells themselves.
	old_dst := row.cells[dst_x]
	row.cells[dst_x] = row.cells[src_x]
	row.cells[src_x] = old_dst
}

// Clear the cells in the given row. This will reclaim memory used
// by graphemes and styles. Note that if the style cleared is still
// active, Page cannot know this and it will still be ref counted down.
// The best solution for this is to artificially increment the ref count
// prior to calling this function.
pub fn (mut self Page) clear_cells(row_idx uint, left uint, end uint) {
	defer { self.assert_integrity() }
	assert row_idx < uint(self.size.rows)
	assert left <= end
	assert end <= uint(self.size.cols)
	mut row := &self.rows[row_idx]
	if row.header.blank {
		return
	}
	cols := uint(self.size.cols)

	// If we have managed memory (styles, graphemes, or hyperlinks)
	// in this row then we go cell by cell and clear them if present.
	if row.header.grapheme {
		for x in left .. end {
			if row.cells[x].has_grapheme() {
				self.clear_grapheme(row_idx, x)
			}
		}
		// If we cleared the full row width, clear the flag.
		if end - left >= cols {
			row.header.grapheme = false
		} else {
			self.update_row_grapheme_flag(row)
		}
	}

	if row.header.hyperlink {
		for x in left .. end {
			if row.cells[x].has_hyperlink {
				key := self.cell_key_at(row_idx, x)
				if self.hyperlink_map.contains(key) {
					hl_id := self.hyperlink_map.get(key) or { panic('missing page map entry') }
					self.hyperlink_set.release(hl_id)
					self.hyperlink_map.delete(key)
				}
				row.cells[x].has_hyperlink = false
			}
		}
		if end - left >= cols {
			row.header.hyperlink = false
		} else {
			self.update_row_hyperlink_flag(row)
		}
	}

	mut cleared := unsafe { row.cells[left..end] }
	if row.header.styled {
		self.styles.release_cells(cleared)
		if end - left >= cols {
			row.header.styled = false
		} else {
			self.update_row_styled_flag(row)
		}
	}

	// Kitty placeholder row flags may be false positives. Ghostty clears a
	// false-positive flag when a full-row clear finds no placeholder cells.
	if row.header.kitty_virtual_placeholder && end - left >= cols {
		mut has_placeholder := false
		for x in left .. end {
			if row.cells[x].codepoint() == kitty_unicode_placeholder {
				has_placeholder = true
				break
			}
		}
		if !has_placeholder {
			row.header.kitty_virtual_placeholder = false
		}
	}

	// The packed default cell is all zero bits. Keep the rest of the row
	// intact when clearing only a range.
	if cleared.len > 0 {
		unsafe { cleared.reset() }
	}
	if left == 0 && end >= cols && !row.header.styled && !row.header.grapheme
		&& !row.header.hyperlink && !row.header.kitty_virtual_placeholder {
		row.header.blank = true
	}
}

// Source getOffset derives managed cell keys directly from the mapping base.
fn (self &Page) key_for_cell(cell &CellData) ?u32 {
	base := uint(self.memory.data)
	target := uint(cell)
	assert target >= base
	offset := target - base
	assert offset <= uint(~u32(0))
	return u32(offset)
}

// Returns the hyperlink ID for the given page-owned cell.
pub fn (self &Page) lookup_hyperlink(cell &CellData) ?HyperlinkId {
	key := self.key_for_cell(cell) or { return none }
	if self.hyperlink_map.contains(key) {
		return self.hyperlink_map.get(key) or { panic('missing page map entry') }
	}
	return none
}

// Index-addressed helper for code that already has a page row and column.
fn (self &Page) lookup_hyperlink_at(row_idx uint, col_idx uint) ?HyperlinkId {
	key := self.cell_key_at(row_idx, col_idx)
	if self.hyperlink_map.contains(key) {
		return self.hyperlink_map.get(key) or { panic('missing page map entry') }
	}
	return none
}

// Clear the hyperlink from the given cell.
//
// In order to update the hyperlink flag on the row, call
// update_row_hyperlink_flag after you finish clearing any
// hyperlinks in the row.
pub fn (mut self Page) clear_hyperlink(row_idx uint, col_idx uint) {
	defer { self.assert_integrity() }
	assert row_idx < uint(self.size.rows)
	assert col_idx < uint(self.size.cols)
	key := self.cell_key_at(row_idx, col_idx)
	hl_id := self.hyperlink_map.get(key) or { return }
	self.hyperlink_set.release(hl_id)
	self.hyperlink_map.delete(key)
	self.rows[row_idx].cells[col_idx].has_hyperlink = false
}

// Convert a hyperlink into a page entry, returning the ID.
//
// To release the memory associated with the given hyperlink,
// release the ID from the hyperlink_set. If the refcount reaches
// zero the slot is freed.
pub fn (mut self Page) insert_hyperlink(link Hyperlink) !HyperlinkId {
	return self.hyperlink_set.add(link)
}

// Set the hyperlink for the given cell. If the cell already has a
// hyperlink, then this will handle memory management and refcount
// update for the prior hyperlink.
//
// DOES NOT increment the reference count for the new hyperlink!
//
// Caller is responsible for updating the refcount in the hyperlink
// set as necessary by calling use_link if the id was not acquired with
// add.
pub fn (mut self Page) set_hyperlink(row_idx uint, col_idx uint, id HyperlinkId) ! {
	defer { self.assert_integrity() }
	assert row_idx < uint(self.size.rows)
	assert col_idx < uint(self.size.cols)
	key := self.cell_key_at(row_idx, col_idx)

	if self.hyperlink_map.contains(key) {
		old_id := self.hyperlink_map.get(key) or { panic('missing page map entry') }
		// Always release the old hyperlink.
		self.hyperlink_set.release(old_id)
		if old_id == id {
			assert self.rows[row_idx].header.hyperlink
			self.rows[row_idx].cells[col_idx].has_hyperlink = true
			return
		}
		self.hyperlink_map.put(key, u16(id))
	} else {
		if self.hyperlink_count() >= self.hyperlink_capacity() {
			return error('HyperlinkMapOutOfMemory')
		}
		self.hyperlink_map.put(key, u16(id))
	}
	self.rows[row_idx].cells[col_idx].has_hyperlink = true
	self.rows[row_idx].header.hyperlink = true
	self.rows[row_idx].header.blank = false
}

// Move the hyperlink from one cell to another. This can't fail
// because we avoid any allocations since we're just moving data.
// Destination must NOT have a hyperlink.
fn (mut self Page) move_hyperlink(src_row uint, src_col uint, dst_row uint, dst_col uint) {
	assert self.rows[src_row].cells[src_col].has_hyperlink
	assert !self.rows[dst_row].cells[dst_col].has_hyperlink
	src_key := self.cell_key_at(src_row, src_col)
	dst_key := self.cell_key_at(dst_row, dst_col)
	hl_id := self.hyperlink_map.get(src_key) or {
		panic('moved hyperlink cell is missing its page mapping')
	}
	self.hyperlink_map.delete(src_key)
	self.hyperlink_map.put(dst_key, u16(hl_id))
	// NOTE: We must not set has_hyperlink here because this
	// function is used in various cases where we swap cell contents
	// and its unsafe. The flip side: the caller must be careful
	// to set the proper cell state to represent the move.
}

// Returns the number of hyperlinks in the page. This isn't the byte
// size but the total number of unique cells that have hyperlink data.
pub fn (self &Page) hyperlink_count() uint {
	return self.hyperlink_map.count()
}

// Returns the hyperlink capacity for the page.
pub fn (self &Page) hyperlink_capacity() uint {
	return Page.layout(self.capacity).hyperlink_map_layout.capacity
}

// Set the graphemes for the given cell. This asserts that the cell
// has no graphemes set, and only contains a single codepoint.
pub fn (mut self Page) set_graphemes(row_idx uint, col_idx uint, cps []u32) ! {
	defer { self.assert_integrity() }
	assert row_idx < uint(self.size.rows)
	assert col_idx < uint(self.size.cols)
	mut row := &self.rows[row_idx]
	mut cell := &row.cells[col_idx]
	assert cell.codepoint > 0
	assert cell.content_tag == .codepoint
	assert cps.len > 0

	offset := self.grapheme_alloc.alloc(uint(cps.len) * uint(sizeof(u32))) or {
		return error('GraphemeAllocOutOfMemory')
	}
	key := self.cell_key_at(row_idx, col_idx)
	if self.grapheme_map.contains(key) || self.grapheme_count() >= self.grapheme_capacity() {
		self.grapheme_alloc.release(offset, uint(cps.len) * uint(sizeof(u32)))
		return error('GraphemeMapOutOfMemory')
	}
	self.grapheme_map.put(key, GraphemeAllocation{
		offset: u32(self.grapheme_alloc.chunks_offset.offset) + u32(offset)
		len:    uint(cps.len)
	})
	self.write_graphemes(offset, cps)

	cell.content_tag = .codepoint_grapheme
	row.header.grapheme = true
	row.header.blank = false
}

// Append a codepoint to the given cell as a grapheme.
@[direct_array_access]
pub fn (mut self Page) append_grapheme(row_idx uint, col_idx uint, cp u32) ! {
	defer { self.assert_integrity() }
	assert row_idx < uint(self.size.rows)
	assert col_idx < uint(self.size.cols)
	mut row := &self.rows[row_idx]
	mut cell := &row.cells[col_idx]
	assert cell.codepoint != 0
	key := self.cell_key_at(row_idx, col_idx)

	if cell.content_tag != .codepoint_grapheme {
		offset := self.grapheme_alloc.alloc(uint(sizeof(u32))) or {
			return error('GraphemeAllocOutOfMemory')
		}
		if self.grapheme_count() >= self.grapheme_capacity() {
			self.grapheme_alloc.release(offset, uint(sizeof(u32)))
			return error('GraphemeMapOutOfMemory')
		}
		self.grapheme_map.put_no_clobber(key, GraphemeAllocation{
			offset: u32(self.grapheme_alloc.chunks_offset.offset) + u32(offset)
			len:    1
		})
		self.write_grapheme_codepoint(offset, 0, cp)
		cell.content_tag = .codepoint_grapheme
		row.header.grapheme = true
		row.header.blank = false
		return
	}

	mut alloc_ptr := self.grapheme_map.get_ptr(key) or {
		panic('grapheme cell is missing its page mapping')
	}
	if alloc_ptr.len % uint(grapheme_chunk_len) != 0 {
		// We have space in our chunk, use it and update length in place.
		self.write_grapheme_codepoint(uint(alloc_ptr.offset) - uint(self.grapheme_alloc.chunks_offset.offset),
			int(alloc_ptr.len), cp)
		unsafe { alloc_ptr.len++ }
		return
	}

	// We don't have enough chunk space so allocate a new, larger slice,
	// copy the old codepoints into it, and free the old one.
	old_len := alloc_ptr.len
	old_offset := uint(alloc_ptr.offset)
	new_len := old_len + 1
	new_offset := self.grapheme_alloc.alloc(new_len * uint(sizeof(u32))) or {
		return error('GraphemeAllocOutOfMemory')
	}
	old := self.grapheme_codepoints(*alloc_ptr)
	self.write_graphemes(new_offset, old)
	self.write_grapheme_codepoint(new_offset, int(old_len), cp)
	self.grapheme_alloc.release(old_offset - uint(self.grapheme_alloc.chunks_offset.offset),
		old_len * uint(sizeof(u32)))
	unsafe {
		alloc_ptr.offset = u32(self.grapheme_alloc.chunks_offset.offset) + u32(new_offset)
		alloc_ptr.len = new_len
	}
}

// grapheme_codepoints returns a borrowed view of a grapheme allocation's
// codepoints in the page's grapheme memory.
fn (self &Page) grapheme_codepoints(allocation GraphemeAllocation) []u32 {
	assert allocation.len > 0
	return unsafe {
		array{
			element_size: int(sizeof(u32))
			data:         &self.memory[int(allocation.offset)]
			len:          int(allocation.len)
			cap:          int(allocation.len)
			flags:        .nofree | .nogrow
		}
	}
}

// write_grapheme_codepoint stores codepoint `i` of the allocation at `offset`.
fn (mut self Page) write_grapheme_codepoint(offset uint, i int, cp u32) {
	unsafe {
		*(&u32(&self.grapheme_alloc.chunks[int(offset) + i * int(sizeof(u32))])) = cp
	}
}

// write_graphemes stores `cps` at the allocation at `offset`.
fn (mut self Page) write_graphemes(offset uint, cps []u32) {
	for i, cp in cps {
		self.write_grapheme_codepoint(offset, i, cp)
	}
}

// Returns the codepoints for the given page-owned cell. These are the
// codepoints in addition to the first codepoint. The first codepoint is NOT
// included since it is on the cell itself.
pub fn (self &Page) lookup_grapheme(cell &CellData) ?[]u32 {
	key := self.key_for_cell(cell) or { return none }
	allocation := self.grapheme_map.get(key) or { return none }
	return self.grapheme_codepoints(allocation)
}

// Index-addressed helper for code that already has a page row and column.
pub fn (self &Page) lookup_grapheme_at(row_idx uint, col_idx uint) ?[]u32 {
	if row_idx >= uint(self.rows.len) {
		return none
	}
	row := self.rows[row_idx]
	if col_idx >= uint(row.cells.len) {
		return none
	}
	key := self.cell_key_at(row_idx, col_idx)
	allocation := self.grapheme_map.get(key) or { return none }
	return self.grapheme_codepoints(allocation)
}

// Move the graphemes from one cell to another. This can't fail
// because we avoid any allocations since we're just moving data.
//
// WARNING: This will NOT change the content_tag on the cells because
// there are scenarios where we want to move graphemes without changing
// the content tag. Callers beware but assert_integrity should catch this.
fn (mut self Page) move_grapheme(src_row uint, src_col uint, dst_row uint, dst_col uint) {
	assert self.rows[src_row].cells[src_col].has_grapheme()
	assert !self.rows[dst_row].cells[dst_col].has_grapheme()
	src_key := self.cell_key_at(src_row, src_col)
	dst_key := self.cell_key_at(dst_row, dst_col)
	allocation := self.grapheme_map.get(src_key) or {
		panic('moved grapheme cell is missing its page mapping')
	}
	self.grapheme_map.delete(src_key)
	self.grapheme_map.put(dst_key, allocation)
}

// Clear the graphemes for a given cell.
//
// In order to update the grapheme flag on the row, call
// update_row_grapheme_flag after you finish clearing any
// graphemes in the row.
pub fn (mut self Page) clear_grapheme(row_idx uint, col_idx uint) {
	defer { self.assert_integrity() }
	assert row_idx < uint(self.size.rows)
	assert col_idx < uint(self.size.cols)
	assert self.rows[row_idx].cells[col_idx].has_grapheme()
	key := self.cell_key_at(row_idx, col_idx)
	allocation := self.grapheme_map.get(key) or {
		panic('cleared grapheme cell is missing its page mapping')
	}
	self.grapheme_alloc.release(uint(allocation.offset) - uint(self.grapheme_alloc.chunks_offset.offset), allocation.len * uint(sizeof(u32)))
	self.grapheme_map.delete(key)
	// Mark that we no longer have graphemes by changing the content tag.
	self.rows[row_idx].cells[col_idx].content_tag = .codepoint
}

// Checks if the row contains any graphemes and sets
// the grapheme flag to false if none are found.
//
// Call after removing graphemes in a row.
pub fn (mut self Page) update_row_grapheme_flag(row &RowData) {
	for cell in row.cells[..int(self.size.cols)] {
		if cell.has_grapheme() {
			return
		}
	}
	unsafe { row.header.grapheme = false }
}

// Returns the number of graphemes in the page. This isn't the byte
// size but the total number of unique cells that have grapheme data.
pub fn (self &Page) grapheme_count() uint {
	return self.grapheme_map.count()
}

// Returns the number of unique cells that the pinned page's grapheme map can
// address without increasing capacity.
@[inline]
pub fn (self &Page) grapheme_capacity() uint {
	return self.grapheme_map.capacity()
}

// Checks if the row contains any hyperlinks and sets
// the hyperlink flag to false if none are found.
//
// Call after removing hyperlinks in a row.
pub fn (mut self Page) update_row_hyperlink_flag(row &RowData) {
	for cell in row.cells[..int(self.size.cols)] {
		if cell.has_hyperlink {
			return
		}
	}
	unsafe { row.header.hyperlink = false }
}

// Checks if the row contains any styles and sets
// the styled flag to false if none are found.
//
// Call after removing styles in a row.
pub fn (mut self Page) update_row_styled_flag(row &RowData) {
	for cell in row.cells[..int(self.size.cols)] {
		if cell.has_styling() {
			return
		}
	}
	unsafe { row.header.styled = false }
}

// Returns true if this page is dirty at all.
pub fn (self &Page) is_dirty() bool {
	if self.dirty {
		return true
	}
	for y in 0 .. int(self.size.rows) {
		if y < self.rows.len && self.rows[y].header.dirty {
			return true
		}
	}
	return false
}

// ============================================================
// Helper: cell key for hyperlink map
// ============================================================

// Compute a unique key for a cell from its row's cell block and column.
fn cell_key(cells_offset uint, col_idx uint, max_cols uint) u32 {
	_ = max_cols
	return u32(cells_offset + col_idx * sizeof(CellData))
}

// cell_key_at returns the managed-memory map key for column col_idx of the
// row at row_idx. It derives from the row's cell block, as Ghostty's keys
// derive from the cell's page offset, so the key follows the row if the
// row moves within the page.
fn (self &Page) cell_key_at(row_idx uint, col_idx uint) u32 {
	return cell_key(uint(self.rows[row_idx].header.cells_offset), col_idx, uint(self.capacity.cols))
}

// row_index returns the index of a row pointer within this page. Ghostty
// addresses rows and cells by pointer and derives offsets from them; V's
// page APIs take indices, so this recovers the index the same way.
pub fn (self &Page) row_index(row &RowData) uint {
	base := uint(voidptr(unsafe { &self.rows[0] }))
	return (uint(voidptr(row)) - base) / uint(sizeof(RowData))
}

// cell_index returns the column of a cell pointer within its row.
pub fn cell_index(row &RowData, cell &CellData) uint {
	base := uint(voidptr(unsafe { &row.cells[0] }))
	return (uint(voidptr(cell)) - base) / uint(sizeof(CellData))
}

// row_cells_at is Ghostty's `cell[0..n]` pointer-to-many slice over a
// row's cells: it aliases the row storage starting at `cell`.
pub fn row_cells_at(row &RowData, cell &CellData, n int) []CellData {
	x := int(cell_index(row, cell))
	return unsafe { row.cells[x..x + n] }
}

// ============================================================
// PageNode - a node in the doubly-linked list of pages
// ============================================================

@[heap]
pub struct PageNode {
pub mut:
	prev         ?&PageNode
	next         ?&PageNode
	data         Page
	serial       u64
	gen          u64
	list_id      u64
	row_offset   u64
	offset_stale bool
	warm_dirty   bool
	cold         &ColdPageData  = unsafe { nil }
	warm_cache   &ColdWarmCache = unsafe { nil }
}

pub fn (self &PageNode) is_cold() bool {
	return !isnil(self.cold) && self.data.rows.len == 0
}

pub fn (mut self PageNode) ensure_warm() {
	if !isnil(self.cold) && self.data.rows.len == 0 && !isnil(self.warm_cache) {
		mut cache := self.warm_cache
		cache.warm_node(mut self)
	}
}

pub fn (mut self PageNode) mark_warm_dirty() {
	if !isnil(self.cold) {
		self.warm_dirty = true
	}
}

// ============================================================
// PageNodeList - doubly-linked list of PageNode
// ============================================================

pub type PageNodeList = datastruct.IntrusiveDoublyLinkedList[PageNode]

// Pop and return the last node.
pub fn (mut self PageNodeList) pop_last() ?&PageNode {
	return self.pop()
}
