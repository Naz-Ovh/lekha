package search

MAX_INPUT_BYTES :: 64 // roman input longer than this is not composed further
MAX_WORD_BYTES :: 256 // one Bangla candidate, UTF-8
MAX_STATES :: 16384 // dictionary walk states per suggestion
MAX_WORDS :: 64 // dictionary words kept per suggestion before ranking
MAX_SEGMENTS :: MAX_INPUT_BYTES // pattern segments per typed input
