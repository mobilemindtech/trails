namespace import ::trails::domain::ActiveRecord
namespace eval ::domain {
  oo::class create Note {
    ActiveRecord {
      table_name note
      fields {
        id    {{id_ int key}       {json id int}}
        title {{title_ string}     {json title str}}
        stars {{stars_ int}        {json stars int}}
        done  {{done_ bool}        {json done bool}}
      }
      validate {
        title {{max_length 40} {unique -nocase}}
        stars {{min 0} {max 10 -message "{label}: 10 at most"}}
      }
    }
  }
}
