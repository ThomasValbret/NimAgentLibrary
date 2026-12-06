import asynchttpserver, logging, os

# Set up logging
logging.initLog()  

# Define the file to store user data
const dataFile = "registrations.txt"

# Home page with registration form
proc home(req: Request) {.async.} =  
    let html = "<html>\n    <body>\n      <h1>Inscription</h1>\n      <form action='/register' method='post'>\n        Nom: <input type='text' name='name'><br>\n        Email: <input type='email' name='email'><br>\n        <input type='submit' value='S’inscrire'>\n      </form>\n    </body>\n    </html>"  
    await req.respond(Http200, html, "text/html")

# Handle registration
proc register(req: Request) {.async.} =  
    let name = req.body.params.get("name")
    let email = req.body.params.get("email")
    if name.len > 0 and email.len > 0:
        # Save to file
        let file = open(dataFile, fmAppend)
        try:
            file.write(name & " " & email & "\n")
        finally:
            file.close()
        await req.respond(Http200, "<html><body><h1>Inscription réussie!</h1><p>Merci pour votre inscription, " & name & "!</p></body></html>", "text/html")
    else:
        await req.respond(Http400, "<html><body><h1>Erreur</h1><p>Les champs nom et email doivent être remplis.</p></body></html>", "text/html")

# Main function to start server
proc main() {.async.} =  
    let host = "127.0.0.1"
    let port = Port(8080)
    let server = newAsyncHttpServer()
    server.serve(Port(port), host)
    echo "Serveur démarré sur http://" & host & ":" & $port

# Start the server
asyncMain main()