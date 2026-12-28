import asynchttpserver, logging, json

# Setup a basic logger
logging.addHandler(logging.stderr)

# In-memory storage for simplicity
var users = @["name,email"]

proc home(req: HttpRequest) {.async.} =
    req.respond(Http200, "<html><body><h1>Welcome to the Nim Server</h1><form method='post' action='/signup'><input type='text' name='name' placeholder='Your Name' required/><input type='email' name='email' placeholder='Your Email' required/><input type='submit' value='Sign Up'/></form></body></html>")

proc signup(req: HttpRequest) {.async.} =
    let name = req.queryParams.get("name")
    let email = req.queryParams.get("email")
    users.add(name & "," & email)  # Store user info
    req.respond(Http200, "<html><body><h1>Thank you for signing up!</h1><p>Name: " & name & "<br>Email: " & email & "</p></body></html>")

proc startServer() {.async.} =
    let server = newAsyncHttpServer()
    server.serve(Port(8080), home)
    server.routes.add("/signup", signup)
    logging.info("Server started at http://localhost:8080")
    await server.serve() 

# Start the server
asyncMain(startServer())