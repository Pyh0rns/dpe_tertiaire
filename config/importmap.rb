# Pin npm packages by running ./bin/importmap

pin "application"
pin "@hotwired/turbo-rails", to: "turbo.min.js"
pin "@hotwired/stimulus", to: "stimulus.min.js"
pin "@hotwired/stimulus-loading", to: "stimulus-loading.js"
pin "leaflet", to: "https://esm.sh/leaflet@1.9.4"
pin "proj4", to: "https://esm.sh/proj4@2.9.1"
pin_all_from "app/javascript/controllers", under: "controllers"
