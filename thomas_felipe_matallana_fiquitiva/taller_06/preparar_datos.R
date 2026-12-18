dir.create("datos",showWarnings=FALSE)
download.file("https://jsonplaceholder.typicode.com/users", "datos/users.json",mode="wb")
