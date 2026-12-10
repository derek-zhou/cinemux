# Multiplex

Multiplex is a web application framework written in Elixir. For anyone stumbles upon here, don't use this, use [Phoenix Liveview](https://www.phoenixframework.org/) instead. I use this because I wrote it, it is 10% the size as Phoenix Liveview, and it does everything I want it to do and no more. Your mileage may vary.

The main design goals of Multiplex is simplicity and robustness wrt. unstable network condition. Multiplex depends on Plug only, and can be used together with Phoenix, replacing or along side Liveview.

## Installation

If [available in Hex](https://hex.pm/docs/publish), the package can be installed
by adding `multiplex` to your list of dependencies in `mix.exs`:

```elixir
def deps do
  [
    {:multiplex, "~> 0.1.0"}
  ]
end
```

Documentation can be generated with [ExDoc](https://github.com/elixir-lang/ex_doc)
and published on [HexDocs](https://hexdocs.pm). Once published, the docs can
be found at <https://hexdocs.pm/multiplex>.

## Clustered Single Page Application

In the beginning, there is Single Page Application (SPA). A SPA ia an application located in one URL and all user interaction within the application will not change the location of the page. A SPA is great until it become so complex that it would be nice to have bookmark-able multiple entry points. Then, it bacomes a MPA.

A Multiple Page Application (MPA) is an application spanning multiple URLs. To stay within the application and give user the illusion of page changing, MPA use the history API to manipulate the location bar and fix the behavior of back/forward buttons with javascript. The good thing is that now we have multiple bookmark-able entry points. However, there are corner cases where back/forward button give unexpected behavior. The problem is that under a MPA, the user naively assumes the back/forward button will travel in time, which is impossible in reality. Any approximation will have some fall out cases.

In comparision, a Clustered Single Page Application (CSPA) is just multiple SPAs hosted on the same domain, sharing one backend (backend logic, in memory state, database, etc). It does not use the history API; to go from one page to another, one simply follow a link. Bookmarking and back/forward buttons work in the same way as the static web. The dowmside is that when navigation happen, the client state is lost. Therefore, for the sake of user experience, a CSPA must minimize client state and use server side state as much as possible.

Multiplex is designed as a framework to build CSPAs.

## Design

A Multiplex application consists of multiple resources, each identified by a URL without the query part. Each resource may support some or all access methods:

* GET from the browser for the initial loading.
* GET from the javascript through fetch. It is used to patch the page content after initial load.
* POST from the javascript through fetch. It is used to send date to the server side and optionally patch the page content after the initial load.

Rendering is done at the server side; html parts are assembled at the client side. There are 2 types of resources: A stateless one which is called a Scene, and a Stateful one which is called a Theater. Resources can be composed together: A Scene or a Theater can be built on top of a base Scene. More advanced composition is possible but is currently untested. When 2 resources are composed together, the uppper layer will occlude divs from the lower layer with the same id. 

### Scene

A Scene is a stateless functional module that is similar to a Plug/Phoenix Controller. In addition to the initial GET for the page, it may handle POSTs and return HTML patches to patch the HTML content. Simple user interactions can be handled this way, while in more complex situations, a Theater with its state managment is more appropriate.

### Theater

A Theater is a GenServer with a callback module. They are at the heart of all interactive and real time functionalities. After initial loading, the user interacts with the theater though POSTs and the theater mutate the html through a parallel long poll loop. A theater may host more than one visitors (multiple seats) at the same time. The theater hold theater wide states and per seat states so each seat may see customized content.

3 fetch based accesses to a running theater are defined:

* GET with a version embedded in the headers. This is a long poll: I have page version X.Y, what is the latest? The theater will reply with rendered html patch against the version that the client holds.
* POST with params (either from a form or Javascript). This is the main way to interact with the theater. There will be no content from the reply; however, the theater-wide states and the per-seat state may be mutated and any page update will be delivered through the long poll as described above.
* POST with opaque body. This is mainly to implement file upload. The possible outcomes are similar to the form POST. 

### HTML patching

Multiplex does not support arbituary HTML diffing and patching; only the full content of named DIVs are tracked. There are 2 kinds of named DIVs:

* A Splice DIV is just a DIV with a global unique name.
* A Shadow DIV is a Splice DIV with a shadow root.

During the initial loading, the DOM is assembled server side and broken down client side to a part library for future updates. In incremental update mode, the Scene/Theater send html patches and the client side update the part library and re-assemble the DOM. Initial loading works even when javascript is disabled. There is no hydration step or double rendering as found in other frameworks.

## Goals

