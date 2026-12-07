angular.module("nextWattApp", [])
  .constant("API", window.API_BASE || "/api")
  .config(["$httpProvider", function ($httpProvider) {
    $httpProvider.defaults.xsrfCookieName = "csrftoken";
    $httpProvider.defaults.xsrfHeaderName = "X-CSRFToken";
  }])
  .factory("GridApi", ["$http", "API", function ($http, API) {
    return {
      summary: function () {
        return $http.get(API + "/summary/").then(function (r) { return r.data; });
      },
      outages: function () {
        return $http.get(API + "/outages/").then(function (r) { return r.data.results; });
      },
      addOutage: function (o) {
        return $http.post(API + "/outages/", o);
      },
      resolve: function (id) {
        return $http.post(API + "/outages/" + id + "/resolve/");
      }
    };
  }])
  .controller("DashboardCtrl", ["GridApi", "$interval", "$scope", function (GridApi, $interval, $scope) {
    var vm = this;
    vm.form = { severity: "medium" };
    vm.summary = {};
    vm.outages = [];

    vm.load = function () {
      GridApi.summary()
        .then(function (d) { vm.summary = d; vm.error = null; })
        .catch(function () { vm.error = "Cannot reach API"; });
      GridApi.outages().then(function (d) { vm.outages = d; });
    };

    vm.fail = function (err) {
      vm.error = (err.status === 401 || err.status === 403)
        ? "Please log in to change data"
        : "Request failed";
    };

    vm.add = function () {
      GridApi.addOutage(vm.form)
        .then(function () { vm.form = { severity: "medium" }; vm.load(); })
        .catch(vm.fail);
    };

    vm.resolve = function (o) {
      GridApi.resolve(o.id).then(vm.load).catch(vm.fail);
    };

    vm.load();
    var timer = $interval(vm.load, 10000);
    $scope.$on("$destroy", function () { $interval.cancel(timer); });
  }]);
