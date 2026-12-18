# @@TITLE@@

A [Trails](https://github.com/mobilemindtech/trails) application.

```sh
./app.tcl dev        # http://localhost:3000, restarts when a file changes
./app.tcl test       # the tests
./app.tcl routes     # the routes
./app.tcl generate scaffold Post title:string body:text
./app.tcl help
```

- `app/controllers`: the controllers (`IndexController` answers `/`)
- `app/views`: the templates; `templates/main.html` is the layout
- `app/domain`, `app/services`, `app/migrations`: models, services, tables
- `app/i18n`: the translations (`en.yaml`, `pt-BR.yaml`)
- `app/assets`: CSS, JS and images, at `/public/...`
- `app/conf/application.yaml`: the configuration
- `plugins`: plugins of the application
