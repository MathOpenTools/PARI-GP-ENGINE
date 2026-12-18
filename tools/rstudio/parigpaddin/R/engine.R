# SPDX-License-Identifier: MIT
# Organization: MathOpenTools
# Copyright (c) 2026 Enrique Pérez Herrero

# One gp per R session, kept open: RStudio runs one chunk at a time
# (Run, Run All), so the state of earlier chunks must survive. As in
# the Quarto engine, a sentinel print() after each chunk marks where its
# output ends.
.gp <- new.env(parent = emptyenv())

#' The knitr engine for gp chunks
#'
#' Runs a gp chunk in a persistent PARI/GP session, so variables and
#' functions defined in one chunk are there in the next, as when Quarto
#' renders the document with the PARI-GP engine. RStudio uses it for
#' Run and Run All on gp chunks; knitr (R Markdown) uses it when
#' rendering. Registered by [register_gp_engine()].
#'
#' The gp executable is the option `parigp.path`, else the environment
#' variable `GP`, else `gp` on the `PATH`. It starts as the Quarto
#' engine starts it: `gp -q -f`, without the user's gprc, plain output.
#' @param options knitr chunk options; `options$code` is the code.
#' @return The chunk's output, as text.
#' @examples
#' if (interactive()) {
#'   register_gp_engine()
#' }
#' @export
eng_gp <- function(options) {
  code <- paste(options$code, collapse = "\n")
  knitting <- isTRUE(getOption("knitr.in.progress"))
  if (!isTRUE(options$eval)) {
    return(if (knitting) knitr::engine_output(options, code, "") else "")
  }
  out <- gp_run(code)
  # gp marks errors and warnings with ***; only a warning is harmless.
  stars <- grepl("^\\s*\\*\\*\\*", out)
  failed <- any(stars & !grepl("\\*\\*\\*\\s+Warning:", out))
  text <- paste(out, collapse = "\n")
  if (knitting) {
    if (failed && !isTRUE(options$error)) {
      stop("gp error in chunk '", options$label, "':\n", text, call. = FALSE)
    }
    return(knitr::engine_output(options, code, text))
  }
  text
}

#' Register the gp knitr engine
#'
#' Makes gp chunks run in a persistent PARI/GP session (see [eng_gp()]).
#' The package registers it when it is loaded after knitr; to have it in
#' every RStudio session, add this to `~/.Rprofile`:
#'
#' `setHook(packageEvent("knitr", "onLoad"), function(...) parigpaddin::register_gp_engine())`
#' @return Nothing; called for its effect on knitr's engines.
#' @examples
#' if (requireNamespace("knitr", quietly = TRUE)) {
#'   register_gp_engine()
#' }
#' @export
register_gp_engine <- function() {
  knitr::knit_engines$set(gp = eng_gp)
  invisible()
}

#' Restart the PARI/GP session
#'
#' Ends the gp session that gp chunks run in; the next chunk starts a
#' new, empty one (in the current working directory).
#' @return Nothing.
#' @examples
#' gp_restart()
#' @export
gp_restart <- function() {
  if (!is.null(.gp$proc) && .gp$proc$is_alive()) .gp$proc$kill()
  .gp$proc <- NULL
  invisible()
}

gp_path <- function() {
  path <- getOption("parigp.path", Sys.getenv("GP"))
  if (nzchar(path)) path.expand(path) else "gp"
}

gp_session <- function() {
  proc <- .gp$proc
  if (!is.null(proc) && proc$is_alive()) {
    return(proc)
  }
  # stderr into stdout, so each error stays next to the chunk's output
  .gp$proc <- processx::process$new(
    gp_path(), c("-q", "-f"),
    stdin = "|", stdout = "|", stderr = "2>&1", wd = getwd()
  )
  .gp$nonce <- paste(sample(c(letters, 0:9), 12, TRUE), collapse = "")
  .gp$count <- 0L
  # The Quarto engine's defaults: plain, predictable output.
  gp_send(paste(
    'default(colors, "no"); default(timer, 0); default(breakloop, 0);',
    "default(readline, 0); default(echo, 0); default(linewrap, 0);"
  ))
  .gp$proc
}

gp_run <- function(code) {
  gp_session()
  gp_send(code)
}

# Send code, then the sentinel on a line of its own (a chunk ending in a
# comment would swallow it otherwise); return the lines gp printed.
gp_send <- function(code) {
  proc <- .gp$proc
  .gp$count <- .gp$count + 1L
  mark <- sprintf("<<<rstudio-pari-gp:%s:%d>>>", .gp$nonce, .gp$count)
  proc$write_input(paste0(sub("\n*$", "", code), "\nprint(\"", mark, "\")\n"))
  lines <- character()
  tryCatch(
    repeat {
      proc$poll_io(200)
      lines <- c(lines, proc$read_output_lines())
      at <- which(endsWith(lines, mark))
      if (length(at)) {
        last <- sub(mark, "", lines[at[1]], fixed = TRUE)
        lines <- c(lines[seq_len(at[1] - 1)], if (nzchar(last)) last)
        return(lines)
      }
      if (!proc$is_alive()) {
        .gp$proc <- NULL
        stop("gp (", gp_path(), ") ended:\n",
          paste(c(lines, proc$read_all_output_lines()), collapse = "\n"),
          call. = FALSE
        )
      }
    },
    interrupt = function(e) {
      gp_restart()
      stop("Interrupted: the gp session was restarted, run the chunks ",
        "again.",
        call. = FALSE
      )
    }
  )
}

.onLoad <- function(libname, pkgname) {
  if (isNamespaceLoaded("knitr")) register_gp_engine()
}
