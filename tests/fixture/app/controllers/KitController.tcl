namespace import ::trails::controllers::Controller
namespace eval ::controllers {
  # The cache and the assets (tests/cache.test)
  oo::class create KitController {
    Controller {}
    method count {req} {
      my render -text [my cache fetch kit:count 60 { incr ::kit_runs; set x "run $::kit_runs" }]
    }
    method page {req} {
      my render -tpl-text {<link href="{{"site.css"|asset}}" integrity="{{css|integrity}}"> <img src="{{img|asset}}">} \
        -model [dict create css site.css img /public/none.png]
    }
  }
}
