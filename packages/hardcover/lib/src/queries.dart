/// The queries, for the schema in
/// https://github.com/hardcoverapp/hardcover-docs/blob/main/schema.graphql.
///
/// Only top-level fields count for the rate limit, so each query asks for everything at
/// once.
library;

const _book = '''
fragment Book on books {
  id
  title
  subtitle
  book_category_id
  compilation
  release_date
  release_year
  users_count
  image { url }
  audiobooks: editions(
    where: {reading_format_id: {_eq: 2}, isbn_13: {_is_null: false}}
    order_by: [{users_count: desc}, {id: asc}]
  ) {
    isbn_13
  }
  audio_covers: editions(
    where: {reading_format_id: {_eq: 2}, image_id: {_is_null: false}}
    order_by: [{users_count: desc}, {id: asc}]
    limit: 5
  ) {
    image { url width height }
  }
  contributions(
    where: {contributor_role: {slug: {_eq: "author"}}}
    order_by: {id: asc}
  ) {
    author { id name }
  }
  book_series(order_by: [{featured: desc}, {position: asc}]) {
    position
    details
    compilation
    series { id name }
  }
}
''';

/// Leaves out books that were merged into another, and those with only a part of one.
const _isWhole = '''
canonical_id: {_is_null: true}
_or: [{is_partial_book: {_eq: false}}, {is_partial_book: {_is_null: true}}]
''';

const booksByIsbn = '''
query BooksByIsbn(\$isbns: [String!]!) {
  editions(
    where: {isbn_13: {_in: \$isbns}}
    order_by: [{users_count: desc}, {id: asc}]
  ) {
    isbn_13
    book {
      ...Book
      canonical { ...Book }
    }
  }
}
$_book''';

const search = r'''
query Search($text: String!, $limit: Int!) {
  search(query: $text, query_type: "Book", per_page: $limit) {
    error
    ids
  }
}
''';

const booksById =
    '''
query BooksById(\$ids: [Int!]!) {
  books(where: {id: {_in: \$ids} $_isWhole}) { ...Book }
}
$_book''';

/// Also those that were merged into another, with that one.
const booksNow = '''
query BooksNow(\$ids: [Int!]!) {
  books(where: {id: {_in: \$ids}}) {
    ...Book
    canonical { ...Book }
  }
}
$_book''';

/// Only exactly these titles, since Hardcover allows nothing else but [search].
const booksByTitle =
    '''
query BooksByTitle(\$titles: [String!]!) {
  books(
    where: {title: {_in: \$titles} $_isWhole}
    order_by: [{users_count: desc}, {id: asc}]
  ) { ...Book }
}
$_book''';

/// Hardcover's own page also has only the most popular book of each position, since not
/// all duplicates are merged.
const series =
    '''
query Series(\$id: Int!) {
  series_by_pk(id: \$id) {
    id
    name
    canonical_id
    is_completed
    primary_books_count
    author { id name }
    numbered: book_series(
      distinct_on: position
      where: {
        position: {_is_null: false}
        compilation: {_eq: false}
        book: {$_isWhole}
      }
      order_by: [{position: asc}, {book: {users_count: desc}}]
    ) { ...Entry }
    others: book_series(
      where: {
        position: {_is_null: true}
        compilation: {_eq: false}
        book: {$_isWhole}
      }
      order_by: [{book: {release_date: asc}}, {id: asc}]
    ) { ...Entry }
    compilations: book_series(
      where: {compilation: {_eq: true}, book: {$_isWhole}}
      order_by: [{position: asc}, {book: {users_count: desc}}]
    ) { ...Entry }
  }
}
fragment Entry on book_series {
  position
  details
  compilation
  book { ...Book }
}
$_book''';

const authorBooks =
    '''
query AuthorBooks(\$id: Int!, \$limit: Int!, \$offset: Int!) {
  authors_by_pk(id: \$id) {
    id
    name
    canonical_id
    contributions(
      where: {
        contributable_type: {_eq: "Book"}
        contributor_role: {slug: {_eq: "author"}}
        book: {$_isWhole}
      }
      order_by: [{book: {users_count: desc}}, {id: asc}]
      limit: \$limit
      offset: \$offset
    ) {
      book { ...Book }
    }
  }
}
$_book''';
