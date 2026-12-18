# SPDX-License-Identifier: MIT
# Organization: MathOpenTools
# Copyright (c) 2026 Enrique Pérez Herrero
#' Insert a PARI/GP code chunk at the cursor
#'
#' Writes an empty gp code chunk on a new line, cursor inside.
#' Bound to the RStudio Addins menu ("Insert PARI/GP chunk").
#' @return Nothing; called for its effect on the editor.
#' @examples
#' if (interactive() && rstudioapi::isAvailable()) {
#'   insert_gp_chunk()
#' }
#' @export
insert_gp_chunk <- function() {
  ctx <- rstudioapi::getSourceEditorContext()
  pos <- ctx$selection[[1]]$range$start
  line <- ctx$contents[pos[1]]
  pre <- if (nzchar(trimws(line))) "\n" else ""
  rstudioapi::insertText(text = paste0(pre, "```{gp}\n\n```\n"), id = ctx$id)
  row <- pos[1] + (if (nzchar(pre)) 2 else 1)
  inside <- rstudioapi::document_position(row, 1)
  rstudioapi::setCursorPosition(inside, id = ctx$id)
}
